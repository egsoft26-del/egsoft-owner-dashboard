-- ============================================================================
-- EG SOFT — خطوة 4 من 30: حساب المالك وجلساته
--
-- الملف الأصلي في المستودع: egsoft-dashboard-owner-login.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — دخول المالك باسم المستخدم
-- ملف تكميلي آمن لو اتنفّذ أكتر من مرة.
--
-- الفكرة:
--   - تطبيق الفرع بيكتب في إعدادات الجهاز اسم مستخدم المالك وكلمة السر (شاشة
--     «حساب المالك على الموقع»)، وبيبعتهما مع تسجيل الفرع ومع كل رفع ساعة،
--     وكلمة السر بتوصل عن طريق set_branch_password بمفتاح الفرع.
--   - الموقع بيحوّلهم لحساب مالك واحد لكل اسم مستخدم: اسم المستخدم + كلمة السر
--     بيفتحوا كل الفروع اللي مسجلة بنفس الاسم، في متجر واحد أو أكتر.
--   - كود الفرع + كلمة السر فضل شغال زي ما هو للفرع اللي صاحبه ما كتبش اسم
--     مستخدم، وبيفتح الفرع ده لوحده.
--
-- اللي بيضيفه:
--   1) أعمدة owner_username / owner_new_account على branches (لو مش موجودة)
--   2) جدول owner_accounts (اسم المستخدم + بصمة كلمة السر + حماية المحاولات)
--   3) تريجر بيحدّث حساب المالك من الفرع، من غير ما يلمس set_branch_password
--   4) جدول dashboard_sessions (توكن الموقع، متخزن مشفّر)
--   5) dashboard_login_owner / dashboard_login_branch / dashboard_session_info
--      / dashboard_logout
--   6) دوال القراءة اللي الموقع بيقرا بيها: الفروع، الأيام، اليوم، الترند،
--      التشغيل، طلب الرفع
--   7) الصلاحيات
--
-- ملاحظة: الدوال القديمة branch_login / branch_session_data / set_branch_password
-- ما بتتغيّرش هنا. الحساب بيتزامن مع الفرع من التريجر، فاللي بيحدد كلمة السر
-- فضل زي ما هو.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1) أعمدة الفرع
--    (لو المشروع بيستخدم النسخة اللي فيها العمودين بالفعل، السطور دي مش بتعمل حاجة)
-- ----------------------------------------------------------------------------
alter table public.branches add column if not exists owner_username text;
alter table public.branches add column if not exists owner_new_account boolean not null default false;

create index if not exists branches_owner_username_idx
  on public.branches (lower(btrim(owner_username)));

-- ----------------------------------------------------------------------------
-- 2) حسابات المالك
--    اسم المستخدم هو المفتاح: كل الفروع اللي بنفس الاسم بتتجمّع على الحساب.
--    كلمة السر بتتخزن بصمتها بس، وبتوصل من تطبيق الفرع (نفس بصمة الفرع).
-- ----------------------------------------------------------------------------
create table if not exists public.owner_accounts (
  id                    uuid primary key default gen_random_uuid(),
  username              text not null,
  username_key          text not null unique,
  password_hash         text,
  shop_id               uuid references public.shops (id) on delete set null,
  created_by_branch_id  uuid references public.branches (id) on delete set null,
  failed_count          integer not null default 0,
  locked_until          timestamptz,
  last_login_at         timestamptz,
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now()
);

alter table public.owner_accounts enable row level security;
-- مفيش أي policy: الحسابات بتتقرا وتتكتب من الدوال بس.

-- ----------------------------------------------------------------------------
-- 3) تريجر: الفرع بيغذّي حساب المالك
--    - أول فرع باسم المستخدم ده بيعمل الحساب وبصمة كلمة السر بتاعته.
--    - الفرع اللي بعده بيتلحق بنفس الحساب، وبصمة كلمة السر ما بتتغيّرش من فرع
--      بره متجر الحساب (فرع تاني ما يقدرش يغيّر كلمة سر مالك متجر تاني).
--    - تغيير كلمة السر من فرع جوه نفس المتجر بيحدّثها (المالك بيغيّرها من جهازه).
-- ----------------------------------------------------------------------------
create or replace function public.sync_owner_account_from_branch()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_key     text := lower(btrim(coalesce(new.owner_username, '')));
  v_account public.owner_accounts;
begin
  if v_key = '' then
    return new;
  end if;

  select * into v_account
  from public.owner_accounts a
  where a.username_key = v_key;

  if not found then
    insert into public.owner_accounts (
      username, username_key, password_hash, shop_id, created_by_branch_id
    )
    values (
      btrim(new.owner_username), v_key, new.login_password_hash, new.shop_id, new.id
    )
    on conflict (username_key) do nothing;
    return new;
  end if;

  if v_account.shop_id = new.shop_id
     and new.login_password_hash is not null
     and new.login_password_hash is distinct from v_account.password_hash then
    update public.owner_accounts
       set password_hash = new.login_password_hash,
           updated_at = now(),
           failed_count = 0,
           locked_until = null
     where id = v_account.id;
  end if;

  return new;
end;
$$;

drop trigger if exists branches_owner_account_sync on public.branches;
create trigger branches_owner_account_sync
  after insert or update of owner_username, login_password_hash on public.branches
  for each row execute function public.sync_owner_account_from_branch();

-- الفروع اللي اتسجلت باسم مستخدم قبل الملف ده: حسابها بيتعمل دلوقتي
insert into public.owner_accounts (
  username, username_key, password_hash, shop_id, created_by_branch_id
)
select distinct on (lower(btrim(b.owner_username)))
       btrim(b.owner_username),
       lower(btrim(b.owner_username)),
       b.login_password_hash,
       b.shop_id,
       b.id
from public.branches b
where coalesce(btrim(b.owner_username), '') <> ''
order by lower(btrim(b.owner_username)),
         (b.login_password_hash is null),
         b.created_at
on conflict (username_key) do nothing;

-- ----------------------------------------------------------------------------
-- 4) جلسات الموقع
--    نوعين: 'owner' (حساب مالك، بيفتح كل فروعه) و 'branch' (كود فرع، بيفتح فرع واحد).
--    التوكن نفسه ما بيتخزنش، بنخزن بصمته (sha256).
-- ----------------------------------------------------------------------------
create table if not exists public.dashboard_sessions (
  id                uuid primary key default gen_random_uuid(),
  kind              text not null check (kind in ('owner', 'branch')),
  owner_account_id  uuid references public.owner_accounts (id) on delete cascade,
  branch_id         uuid references public.branches (id) on delete cascade,
  token_hash        text not null unique,
  created_at        timestamptz not null default now(),
  expires_at        timestamptz not null,
  last_used_at      timestamptz,
  revoked_at        timestamptz,
  constraint dashboard_sessions_kind_target check (
    (kind = 'owner' and owner_account_id is not null) or
    (kind = 'branch' and branch_id is not null)
  )
);

create index if not exists dashboard_sessions_account_idx
  on public.dashboard_sessions (owner_account_id, created_at desc);
create index if not exists dashboard_sessions_branch_idx
  on public.dashboard_sessions (branch_id, created_at desc);

alter table public.dashboard_sessions enable row level security;
-- مفيش أي policy: الجلسات بتتقرا وتتكتب من الدوال بس.

-- ----------------------------------------------------------------------------
-- 5) الدوال المساعدة
-- ----------------------------------------------------------------------------

-- فروع الجلسة: كل فروع اسم المستخدم، أو الفرع الواحد بتاع جلسة الكود.
create or replace function public.dashboard_session_branch_ids(p_token text)
returns uuid[]
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.dashboard_sessions;
begin
  if coalesce(btrim(p_token), '') = '' then
    raise exception 'الجلسة مطلوبة، سجّل دخول تاني' using errcode = '28000';
  end if;

  select * into v_session
  from public.dashboard_sessions s
  where s.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
    and s.revoked_at is null
    and s.expires_at > now();

  if not found then
    raise exception 'الجلسة انتهت، سجّل دخول تاني' using errcode = '28000';
  end if;

  update public.dashboard_sessions set last_used_at = now() where id = v_session.id;

  if v_session.kind = 'branch' then
    return array[v_session.branch_id];
  end if;

  return (
    select coalesce(array_agg(b.id order by b.created_at), '{}'::uuid[])
    from public.branches b
    join public.owner_accounts a on a.id = v_session.owner_account_id
    where lower(btrim(coalesce(b.owner_username, ''))) = a.username_key
  );
end;
$$;

-- نفس الفروع، بس محدودة باللي الموقع طلبه: توكن فرع ما يقدرش يقرا فرع تاني.
create or replace function public.dashboard_scoped_branch_ids(p_token text, p_branch_ids uuid[])
returns uuid[]
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_allowed uuid[] := public.dashboard_session_branch_ids(p_token);
  v_wanted  uuid[];
begin
  if p_branch_ids is null or cardinality(p_branch_ids) = 0 then
    return v_allowed;
  end if;
  select coalesce(array_agg(id), '{}'::uuid[]) into v_wanted
  from unnest(p_branch_ids) as id
  where id = any(v_allowed);
  return v_wanted;
end;
$$;

-- توكن عشوائي + بصمته
create or replace function public.dashboard_new_token()
returns text
language sql
volatile
as $$
  select replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '')
$$;

-- ----------------------------------------------------------------------------
-- 6) دخول المالك: اسم المستخدم + كلمة السر
-- ----------------------------------------------------------------------------
create or replace function public.dashboard_login_owner(
  p_username text,
  p_password text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account public.owner_accounts;
  v_token   text;
  v_expires timestamptz := now() + interval '12 hours';
  v_generic text := 'اسم المستخدم أو كلمة السر غلط';
  v_branches integer;
begin
  if coalesce(btrim(p_username), '') = '' or coalesce(p_password, '') = '' then
    raise exception 'اسم المستخدم وكلمة السر مطلوبين' using errcode = '22023';
  end if;

  select * into v_account
  from public.owner_accounts a
  where a.username_key = lower(btrim(p_username));

  -- الفشل بيرجع ok=false مش exception، عشان عدّاد المحاولات يتسجل فعلًا
  if not found then
    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  if v_account.password_hash is null then
    return jsonb_build_object(
      'ok', false,
      'error', 'الحساب ده لسه ما اتظبطتلوش كلمة سر. افتح إعدادات الجهاز الرئيسي في الفرع، وفي «حساب المالك على الموقع» اكتب اسم المستخدم ده وكلمة السر.'
    );
  end if;

  if v_account.locked_until is not null and v_account.locked_until > now() then
    return jsonb_build_object(
      'ok', false,
      'error', 'محاولات كتير غلط. جرّب تاني بعد ربع ساعة.',
      'locked_until', v_account.locked_until
    );
  end if;

  if extensions.crypt(p_password, v_account.password_hash) <> v_account.password_hash then
    update public.owner_accounts
       set failed_count = case
             when failed_count + 1 >= 5 then 0
             else failed_count + 1
           end,
           locked_until = case
             when failed_count + 1 >= 5 then now() + interval '15 minutes'
             else locked_until
           end
     where id = v_account.id;

    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  update public.owner_accounts
     set failed_count = 0,
         locked_until = null,
         last_login_at = now()
   where id = v_account.id;

  v_token := public.dashboard_new_token();

  insert into public.dashboard_sessions (kind, owner_account_id, token_hash, expires_at)
  values (
    'owner',
    v_account.id,
    encode(extensions.digest(v_token, 'sha256'), 'hex'),
    v_expires
  );

  delete from public.dashboard_sessions
  where owner_account_id = v_account.id
    and expires_at < now() - interval '7 days';

  select count(*) into v_branches
  from public.branches b
  where lower(btrim(coalesce(b.owner_username, ''))) = v_account.username_key;

  return jsonb_build_object(
    'ok', true,
    'kind', 'owner',
    'token', v_token,
    'expires_at', v_expires,
    'username', v_account.username,
    'branches', v_branches
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 7) دخول الفرع: كود + كلمة سر (لللي ما كتبش اسم مستخدم)
--    نفس بصمة كلمة السر وحماية المحاولات اللي في الفرع، وجلسة نوعها 'branch'.
-- ----------------------------------------------------------------------------
create or replace function public.dashboard_login_branch(
  p_code     text,
  p_password text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch  public.branches;
  v_shop    public.shops;
  v_token   text;
  v_expires timestamptz := now() + interval '12 hours';
  v_generic text := 'كود الفرع أو كلمة السر غلط';
begin
  if coalesce(btrim(p_code), '') = '' or coalesce(p_password, '') = '' then
    raise exception 'كود الفرع وكلمة السر مطلوبين' using errcode = '22023';
  end if;

  select * into v_branch
  from public.branches b
  where upper(coalesce(b.code, '')) = upper(btrim(p_code))
  limit 1;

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

  v_token := public.dashboard_new_token();

  insert into public.dashboard_sessions (kind, branch_id, token_hash, expires_at)
  values (
    'branch',
    v_branch.id,
    encode(extensions.digest(v_token, 'sha256'), 'hex'),
    v_expires
  );

  delete from public.dashboard_sessions
  where branch_id = v_branch.id
    and expires_at < now() - interval '7 days';

  return jsonb_build_object(
    'ok', true,
    'kind', 'branch',
    'token', v_token,
    'expires_at', v_expires,
    'username', null,
    'branch', jsonb_build_object(
      'id', v_branch.id,
      'name', v_branch.name,
      'code', v_branch.code,
      'currency', v_branch.currency
    ),
    'shop', jsonb_build_object('name', v_shop.name, 'code', v_shop.code),
    'branches', 1
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 8) بيانات الجلسة (الموقع بيتأكد بيها من التوكن المحفوظ)
-- ----------------------------------------------------------------------------
create or replace function public.dashboard_session_info(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.dashboard_sessions;
  v_account public.owner_accounts;
  v_branch  public.branches;
  v_ids     uuid[];
begin
  v_ids := public.dashboard_session_branch_ids(p_token);

  select * into v_session
  from public.dashboard_sessions s
  where s.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
    and s.revoked_at is null
    and s.expires_at > now();

  if v_session.kind = 'owner' then
    select * into v_account from public.owner_accounts a where a.id = v_session.owner_account_id;
    return jsonb_build_object(
      'ok', true,
      'kind', 'owner',
      'username', v_account.username,
      'expires_at', v_session.expires_at,
      'branches', cardinality(v_ids)
    );
  end if;

  select * into v_branch from public.branches b where b.id = v_session.branch_id;
  return jsonb_build_object(
    'ok', true,
    'kind', 'branch',
    'username', null,
    'branch', jsonb_build_object(
      'id', v_branch.id,
      'name', v_branch.name,
      'code', v_branch.code,
      'currency', v_branch.currency
    ),
    'expires_at', v_session.expires_at,
    'branches', 1
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 9) خروج
-- ----------------------------------------------------------------------------
create or replace function public.dashboard_logout(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  update public.dashboard_sessions
     set revoked_at = now()
   where token_hash = encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex')
     and revoked_at is null;

  get diagnostics v_count = row_count;
  return jsonb_build_object('ok', true, 'revoked', v_count);
end;
$$;

-- ----------------------------------------------------------------------------
-- 10) القراءة: الفروع
--     كل أعمدة الفرع ما عدا مفتاح الرفع وأعمدة كلمة السر.
--     (بنشيل بالاسم مش بنعدّد الأعمدة، عشان أي عمود جديد على branches يظهر
--      للموقع من غير ما نلمس الدالة، والمفاتيح ما تتسرّبش.)
-- ----------------------------------------------------------------------------
create or replace function public.dashboard_branches(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ids uuid[] := public.dashboard_session_branch_ids(p_token);
begin
  return coalesce((
    select jsonb_agg(
             to_jsonb(b)
               - 'ingest_key'
               - 'login_password_hash'
               - 'login_password_updated_at'
               - 'login_failed_count'
               - 'login_locked_until'
             order by b.created_at
           )
    from public.branches b
    where b.id = any(v_ids)
  ), '[]'::jsonb);
end;
$$;

-- ----------------------------------------------------------------------------
-- 11) القراءة: الأيام اللي فيها بيانات
-- ----------------------------------------------------------------------------
create or replace function public.dashboard_days(
  p_token      text,
  p_branch_ids uuid[],
  p_since      date
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ids uuid[] := public.dashboard_scoped_branch_ids(p_token, p_branch_ids);
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object('branch_id', d.branch_id, 'business_date', d.business_date)
                     order by d.business_date desc)
    from (
      select distinct h.branch_id, h.business_date
      from public.hourly_summaries h
      where h.branch_id = any(v_ids)
        and h.business_date >= p_since
      order by h.business_date desc
      limit 5000
    ) d
  ), '[]'::jsonb);
end;
$$;

-- ----------------------------------------------------------------------------
-- 12) القراءة: يوم واحد (ملخصات الساعة)
-- ----------------------------------------------------------------------------
create or replace function public.dashboard_day(
  p_token      text,
  p_branch_ids uuid[],
  p_date       date
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ids uuid[] := public.dashboard_scoped_branch_ids(p_token, p_branch_ids);
begin
  return coalesce((
    select jsonb_agg(to_jsonb(h) order by h.bucket_hour)
    from public.hourly_summaries h
    where h.branch_id = any(v_ids)
      and h.business_date = p_date
  ), '[]'::jsonb);
end;
$$;

-- ----------------------------------------------------------------------------
-- 13) القراءة: الترند (مبيعات كل يوم لكل فرع)
-- ----------------------------------------------------------------------------
create or replace function public.dashboard_trend(
  p_token      text,
  p_branch_ids uuid[],
  p_start      date,
  p_end        date
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ids uuid[] := public.dashboard_scoped_branch_ids(p_token, p_branch_ids);
begin
  return coalesce((
    select jsonb_agg(
             jsonb_build_object(
               'branch_id', t.branch_id,
               'business_date', t.business_date,
               'sales_total', t.sales_total
             )
             order by t.business_date
           )
    from (
      select h.branch_id, h.business_date, sum(h.sales_total) as sales_total
      from public.hourly_summaries h
      where h.branch_id = any(v_ids)
        and h.business_date >= p_start
        and h.business_date <= p_end
      group by h.branch_id, h.business_date
    ) t
  ), '[]'::jsonb);
end;
$$;

-- ----------------------------------------------------------------------------
-- 14) القراءة: التشغيل (الموظفين وحضور اليوم)
-- ----------------------------------------------------------------------------
create or replace function public.dashboard_ops(
  p_token      text,
  p_branch_ids uuid[],
  p_work_date  date
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ids uuid[] := public.dashboard_scoped_branch_ids(p_token, p_branch_ids);
begin
  return jsonb_build_object(
    'staff', coalesce((
      select jsonb_agg(to_jsonb(s) order by s.name)
      from public.staff s
      where s.branch_id = any(v_ids)
        and s.is_active = true
    ), '[]'::jsonb),
    'attendance', coalesce((
      select jsonb_agg(to_jsonb(a))
      from public.attendance a
      where a.branch_id = any(v_ids)
        and a.work_date = p_work_date
    ), '[]'::jsonb)
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 15) طلب الرفع من الفرع (نفس سلوك request_branch_sync، بس بالتوكن)
-- ----------------------------------------------------------------------------
create or replace function public.dashboard_request_sync(
  p_token      text,
  p_branch_ids uuid[]
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ids       uuid[] := public.dashboard_scoped_branch_ids(p_token, p_branch_ids);
  v_branch_id uuid;
  v_existing  public.sync_requests;
  v_requested integer := 0;
begin
  foreach v_branch_id in array v_ids loop
    select * into v_existing
    from public.sync_requests r
    where r.branch_id = v_branch_id
      and r.completed_at is null
      and r.requested_at > now() - interval '2 minutes'
    order by r.requested_at desc
    limit 1;

    if found then
      v_requested := v_requested + 1;
      continue;
    end if;

    insert into public.sync_requests (shop_id, branch_id)
    select b.shop_id, b.id from public.branches b where b.id = v_branch_id;

    delete from public.sync_requests
    where branch_id = v_branch_id
      and requested_at < now() - interval '7 days';

    v_requested := v_requested + 1;
  end loop;

  return jsonb_build_object('ok', true, 'requested', v_requested);
end;
$$;

-- ----------------------------------------------------------------------------
-- 16) الصلاحيات
-- ----------------------------------------------------------------------------
revoke all on public.owner_accounts from anon, authenticated;
revoke all on public.dashboard_sessions from anon, authenticated;

revoke all on function public.sync_owner_account_from_branch() from public;
revoke all on function public.dashboard_session_branch_ids(text) from public;
revoke all on function public.dashboard_scoped_branch_ids(text, uuid[]) from public;
revoke all on function public.dashboard_new_token() from public;

revoke all on function public.dashboard_login_owner(text, text) from public;
grant execute on function public.dashboard_login_owner(text, text) to anon, authenticated;

revoke all on function public.dashboard_login_branch(text, text) from public;
grant execute on function public.dashboard_login_branch(text, text) to anon, authenticated;

revoke all on function public.dashboard_session_info(text) from public;
grant execute on function public.dashboard_session_info(text) to anon, authenticated;

revoke all on function public.dashboard_logout(text) from public;
grant execute on function public.dashboard_logout(text) to anon, authenticated;

revoke all on function public.dashboard_branches(text) from public;
grant execute on function public.dashboard_branches(text) to anon, authenticated;

revoke all on function public.dashboard_days(text, uuid[], date) from public;
grant execute on function public.dashboard_days(text, uuid[], date) to anon, authenticated;

revoke all on function public.dashboard_day(text, uuid[], date) from public;
grant execute on function public.dashboard_day(text, uuid[], date) to anon, authenticated;

revoke all on function public.dashboard_trend(text, uuid[], date, date) from public;
grant execute on function public.dashboard_trend(text, uuid[], date, date) to anon, authenticated;

revoke all on function public.dashboard_ops(text, uuid[], date) from public;
grant execute on function public.dashboard_ops(text, uuid[], date) to anon, authenticated;

revoke all on function public.dashboard_request_sync(text, uuid[]) from public;
grant execute on function public.dashboard_request_sync(text, uuid[]) to anon, authenticated;

-- ----------------------------------------------------------------------------
-- 17) تحقق سريع (بيطبع نتيجة، مش بيغيّر حاجة)
-- ----------------------------------------------------------------------------
do $$
declare
  v_cols    integer;
  v_tables  integer;
  v_funcs   integer;
  v_accounts integer;
begin
  select count(*) into v_cols
  from information_schema.columns
  where table_schema = 'public' and table_name = 'branches'
    and column_name in ('owner_username', 'owner_new_account');

  select count(*) into v_tables
  from information_schema.tables
  where table_schema = 'public'
    and table_name in ('owner_accounts', 'dashboard_sessions');

  select count(*) into v_funcs
  from information_schema.routines
  where routine_schema = 'public'
    and routine_name in (
      'dashboard_login_owner', 'dashboard_login_branch', 'dashboard_session_info',
      'dashboard_logout', 'dashboard_branches', 'dashboard_days', 'dashboard_day',
      'dashboard_trend', 'dashboard_ops', 'dashboard_request_sync'
    );

  select count(*) into v_accounts from public.owner_accounts;

  raise notice 'أعمدة اسم المستخدم على branches: % من 2', v_cols;
  raise notice 'الجداول الجديدة: % من 2', v_tables;
  raise notice 'دوال الموقع: % من 10', v_funcs;
  raise notice 'حسابات مالك متزامنة من الفروع: %', v_accounts;
end;
$$;
