-- ============================================================================
-- EG SOFT — خطوة 3 من 29: كلمة سر الفرع، وعمود branches.login_password_hash
--
-- الملف الأصلي في المستودع: egsoft-dashboard-branch-login.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — دخول الفرع بكود وكلمة سر
-- ملف تكميلي آمن لو اتنفّذ أكتر من مرة.
--
-- الفكرة:
--   - كل فرع ليه كلمة سر بيحددها من تطبيق الفرع (بمفتاح الرفع، من غير القديمة).
--   - الموقع بياخد كود الفرع + كلمة السر، ويرجّع توكن قصير العمر مربوط بالفرع ده.
--   - كل قراءة بعد كده بتمر بدالة واحدة بتقرا بالتوكن، فالتوكن ما يفتحش غير الفرع بتاعه.
--
-- اللي بيضيفه:
--   1) أعمدة كلمة السر وحماية المحاولات على branches
--   2) جدول branch_sessions (التوكن متخزن مشفّر)
--   3) set_branch_password / branch_login / branch_session_data / branch_logout
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1) أعمدة الفرع
-- ----------------------------------------------------------------------------
alter table public.branches add column if not exists login_password_hash text;
alter table public.branches add column if not exists login_password_updated_at timestamptz;
alter table public.branches add column if not exists login_failed_count integer not null default 0;
alter table public.branches add column if not exists login_locked_until timestamptz;

-- كود الفرع بيتولد تلقائي لو مش موجود، ولازم يكون فريد على مستوى المشروع
alter table public.branches
  alter column code set default upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 6));

update public.branches
   set code = upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 6))
 where code is null;

create unique index if not exists branches_code_global_unique
  on public.branches (upper(code))
  where code is not null;

-- ----------------------------------------------------------------------------
-- 2) جدول الجلسات
--    التوكن نفسه ما بيتخزنش، بنخزن بصمته (sha256).
-- ----------------------------------------------------------------------------
create table if not exists public.branch_sessions (
  id            uuid primary key default gen_random_uuid(),
  branch_id     uuid not null references public.branches (id) on delete cascade,
  shop_id       uuid not null references public.shops (id) on delete cascade,
  token_hash    text not null unique,
  created_at    timestamptz not null default now(),
  expires_at    timestamptz not null,
  last_used_at  timestamptz,
  revoked_at    timestamptz
);

create index if not exists branch_sessions_branch_idx
  on public.branch_sessions (branch_id, created_at desc);

alter table public.branch_sessions enable row level security;
-- مفيش أي policy: الجلسات بتتقرا وتتكتب من الدوال بس.

-- ----------------------------------------------------------------------------
-- 3) تحديد كلمة سر الفرع (من تطبيق الفرع، بمفتاح الرفع)
--    مش محتاج القديمة: مفتاح الرفع هو السلطة.
-- ----------------------------------------------------------------------------
create or replace function public.set_branch_password(
  p_branch_id   uuid,
  p_ingest_key  text,
  p_password    text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch public.branches;
begin
  if length(coalesce(p_password, '')) < 8 then
    raise exception 'كلمة السر لازم 8 حروف أو أكتر' using errcode = '22023';
  end if;

  select * into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  update public.branches
     set login_password_hash = extensions.crypt(p_password, extensions.gen_salt('bf')),
         login_password_updated_at = now(),
         login_failed_count = 0,
         login_locked_until = null
   where id = v_branch.id;

  -- تغيير كلمة السر بيقفل أي جلسة مفتوحة للفرع
  update public.branch_sessions
     set revoked_at = now()
   where branch_id = v_branch.id
     and revoked_at is null;

  return jsonb_build_object(
    'ok', true,
    'branch_id', v_branch.id,
    'branch_code', v_branch.code,
    'updated_at', now()
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 4) دخول الفرع: كود + كلمة سر → توكن
-- ----------------------------------------------------------------------------
create or replace function public.branch_login(
  p_code     text,
  p_password text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch   public.branches;
  v_shop     public.shops;
  v_token    text;
  v_expires  timestamptz := now() + interval '12 hours';
  v_id       uuid;
  v_generic  text := 'كود الفرع أو كلمة السر غلط';
begin
  if coalesce(trim(p_code), '') = '' or coalesce(p_password, '') = '' then
    raise exception 'كود الفرع وكلمة السر مطلوبين' using errcode = '22023';
  end if;

  select * into v_branch
  from public.branches b
  where upper(coalesce(b.code, '')) = upper(trim(p_code))
  limit 1;

  -- الفشل بيرجع ok=false مش exception، عشان عدّاد المحاولات يتسجل فعلًا
  -- (لو رمينا exception بيتلغي التحديث كله مع المعاملة)
  if not found or v_branch.login_password_hash is null then
    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  if v_branch.login_locked_until is not null and v_branch.login_locked_until > now() then
    return jsonb_build_object(
      'ok', false,
      'error', 'محاولات كتير غلط. جرّب تاني بعد ربع ساعة.',
      'locked_until', v_branch.login_locked_until
    );
  end if;

  if extensions.crypt(p_password, v_branch.login_password_hash) <> v_branch.login_password_hash then
    update public.branches
       set login_failed_count = case
             when login_failed_count + 1 >= 5 then 0
             else login_failed_count + 1
           end,
           login_locked_until = case
             when login_failed_count + 1 >= 5 then now() + interval '15 minutes'
             else login_locked_until
           end
     where id = v_branch.id;

    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  select * into v_shop from public.shops s where s.id = v_branch.shop_id;

  update public.branches
     set login_failed_count = 0,
         login_locked_until = null
   where id = v_branch.id;

  v_token := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');

  insert into public.branch_sessions (branch_id, shop_id, token_hash, expires_at)
  values (
    v_branch.id,
    v_branch.shop_id,
    encode(extensions.digest(v_token, 'sha256'), 'hex'),
    v_expires
  )
  returning id into v_id;

  delete from public.branch_sessions
  where branch_id = v_branch.id
    and expires_at < now() - interval '7 days';

  return jsonb_build_object(
    'ok', true,
    'token', v_token,
    'expires_at', v_expires,
    'branch', jsonb_build_object(
      'id', v_branch.id,
      'name', v_branch.name,
      'code', v_branch.code,
      'currency', v_branch.currency,
      'timezone', v_branch.timezone
    ),
    'shop', jsonb_build_object('name', v_shop.name, 'code', v_shop.code)
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 5) كل اللي الموقع محتاجه لفرع واحد، بالتوكن
--    p_date ممكن تبقى null → أحدث يوم فيه بيانات
-- ----------------------------------------------------------------------------
create or replace function public.branch_session_data(
  p_token text,
  p_date  date default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session  public.branch_sessions;
  v_branch   public.branches;
  v_shop     public.shops;
  v_date     date;
  v_open     boolean;
begin
  if coalesce(p_token, '') = '' then
    raise exception 'التوكن مطلوب' using errcode = '28000';
  end if;

  select * into v_session
  from public.branch_sessions s
  where s.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
    and s.revoked_at is null
    and s.expires_at > now();

  if not found then
    raise exception 'الجلسة انتهت، سجّل دخول تاني' using errcode = '28000';
  end if;

  select * into v_branch from public.branches b where b.id = v_session.branch_id;
  select * into v_shop from public.shops s where s.id = v_branch.shop_id;

  update public.branch_sessions set last_used_at = now() where id = v_session.id;

  v_date := coalesce(
    p_date,
    (select max(business_date) from public.hourly_summaries where branch_id = v_branch.id)
  );

  -- الفرع شغال دلوقتي؟ (من مواعيد الفتح والقفل بتوقيت الفرع)
  v_open := (
    case
      when v_branch.closes_at > v_branch.opens_at then
        (now() at time zone v_branch.timezone)::time between v_branch.opens_at and v_branch.closes_at
      else
        (now() at time zone v_branch.timezone)::time >= v_branch.opens_at
        or (now() at time zone v_branch.timezone)::time < v_branch.closes_at
    end
  );

  return jsonb_build_object(
    'session', jsonb_build_object('expires_at', v_session.expires_at),
    'branch', jsonb_build_object(
      'id', v_branch.id,
      'name', v_branch.name,
      'code', v_branch.code,
      'currency', v_branch.currency,
      'timezone', v_branch.timezone,
      'opens_at', v_branch.opens_at,
      'closes_at', v_branch.closes_at,
      'is_open', v_open,
      'last_seen_at', v_branch.last_seen_at
    ),
    'shop', jsonb_build_object('name', v_shop.name, 'code', v_shop.code),
    'date', v_date,
    'days', (
      select coalesce(jsonb_agg(d.business_date order by d.business_date desc), '[]'::jsonb)
      from (
        select distinct business_date
        from public.hourly_summaries
        where branch_id = v_branch.id
        order by business_date desc
        limit 60
      ) d
    ),
    'day', (
      select jsonb_build_object(
        'sales', coalesce(sum(sales_total), 0),
        'orders', coalesce(sum(orders_count), 0),
        'cancelled_orders', coalesce(sum(cancelled_orders), 0),
        'cancelled_amount', coalesce(sum(cancelled_amount), 0),
        'cash', coalesce(sum(cash_total), 0),
        'card', coalesce(sum(card_total), 0),
        'wallet', coalesce(sum(wallet_total), 0),
        'expenses_total', coalesce(sum(expenses_total), 0),
        'returns_count', coalesce(sum(returns_count), 0),
        'returns_amount', coalesce(sum(returns_amount), 0),
        'open_tables', coalesce((array_agg(open_tables order by bucket_hour desc))[1], 0),
        'running_delivery', coalesce((array_agg(running_delivery order by bucket_hour desc))[1], 0),
        'items', (
          select coalesce(jsonb_agg(x order by x->>'quantity' desc), '[]'::jsonb)
          from (
            select jsonb_build_object(
                     'name', coalesce(i->>'name', 'صنف'),
                     'category', coalesce(i->>'category', ''),
                     'quantity', sum(coalesce((i->>'quantity')::numeric, 0)),
                     'revenue', sum(coalesce((i->>'revenue')::numeric, 0))
                   ) as x
            from public.hourly_summaries h, jsonb_array_elements(h.top_items) i
            where h.branch_id = v_branch.id and h.business_date = v_date
            group by coalesce(i->>'name', 'صنف'), coalesce(i->>'category', '')
          ) t
        ),
        'expenses', (
          select coalesce(jsonb_agg(x order by x->>'amount' desc), '[]'::jsonb)
          from (
            select jsonb_build_object(
                     'category', coalesce(e->>'category', 'مصروف'),
                     'amount', sum(coalesce((e->>'amount')::numeric, 0))
                   ) as x
            from public.hourly_summaries h, jsonb_array_elements(h.expenses) e
            where h.branch_id = v_branch.id and h.business_date = v_date
            group by coalesce(e->>'category', 'مصروف')
          ) t
        ),
        'returns', (
          select coalesce(jsonb_agg(x order by x->>'at' desc), '[]'::jsonb)
          from (
            select jsonb_build_object(
                     'kind', coalesce(r->>'kind', 'cancel'),
                     'reference', coalesce(r->>'reference', '—'),
                     'amount', coalesce((r->>'amount')::numeric, 0),
                     'reason', coalesce(r->>'reason', ''),
                     'by', coalesce(r->>'by', ''),
                     'at', coalesce(r->>'at', h.bucket_hour::text)
                   ) as x
            from public.hourly_summaries h, jsonb_array_elements(h.returns_items) r
            where h.branch_id = v_branch.id and h.business_date = v_date
          ) t
        )
      )
      from public.hourly_summaries
      where branch_id = v_branch.id and business_date = v_date
    ),
    'previous_sales', (
      select coalesce(sum(sales_total), 0)
      from public.hourly_summaries
      where branch_id = v_branch.id and business_date = v_date - 1
    ),
    'trend', (
      select coalesce(jsonb_agg(jsonb_build_object('date', business_date, 'sales', total) order by business_date), '[]'::jsonb)
      from (
        select business_date, sum(sales_total) as total
        from public.hourly_summaries
        where branch_id = v_branch.id
          and business_date between v_date - 6 and v_date
        group by business_date
      ) t
    ),
    'staff', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', st.id,
               'name', st.name,
               'role', coalesce(st.role, ''),
               'checked_in', a.check_in_at is not null,
               'check_in_at', a.check_in_at,
               'late_minutes', coalesce(a.late_minutes, 0)
             ) order by st.name), '[]'::jsonb)
      from public.staff st
      left join public.attendance a
        on a.staff_id = st.id
       and a.work_date = (now() at time zone v_branch.timezone)::date
      where st.branch_id = v_branch.id
        and st.is_active
    )
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 6) خروج
-- ----------------------------------------------------------------------------
create or replace function public.branch_logout(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.branch_sessions
     set revoked_at = now()
   where token_hash = encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex')
     and revoked_at is null;
  return jsonb_build_object('ok', true);
end;
$$;

-- ----------------------------------------------------------------------------
-- 7) الصلاحيات
-- ----------------------------------------------------------------------------
revoke all on public.branch_sessions from anon, authenticated;

revoke all on function public.set_branch_password(uuid, text, text) from public;
grant execute on function public.set_branch_password(uuid, text, text) to anon, authenticated;

revoke all on function public.branch_login(text, text) from public;
grant execute on function public.branch_login(text, text) to anon, authenticated;

revoke all on function public.branch_session_data(text, date) from public;
grant execute on function public.branch_session_data(text, date) to anon, authenticated;

revoke all on function public.branch_logout(text) from public;
grant execute on function public.branch_logout(text) to anon, authenticated;

-- ----------------------------------------------------------------------------
-- 8) تحقق
-- ----------------------------------------------------------------------------
do $$
declare
  v_cols integer;
  v_tbl integer;
begin
  select count(*) into v_cols
  from information_schema.columns
  where table_schema = 'public' and table_name = 'branches'
    and column_name in ('login_password_hash', 'login_failed_count', 'login_locked_until');

  select count(*) into v_tbl
  from information_schema.tables
  where table_schema = 'public' and table_name = 'branch_sessions';

  raise notice 'أعمدة كلمة السر: % من 3', v_cols;
  raise notice 'branch_sessions: %', case when v_tbl = 1 then 'جاهز' else 'ناقص' end;
end;
$$;
