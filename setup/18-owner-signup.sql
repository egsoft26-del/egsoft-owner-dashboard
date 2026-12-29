-- ============================================================================
-- EG SOFT — خطوة 18 من 29: حساب المالك: تسجيل، كود المطعم، ربط الفروع، أول مطعم من التطبيق
--
-- الملف الأصلي في المستودع: egsoft-dashboard-owner-signup.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — حساب المالك: التسجيل، كود المطعم، استرجاع كلمة السر
-- ملف تكميلي آمن لو اتنفّذ أكتر من مرة.
--
-- الفكرة:
--   - كل مطعم ليه كود واحد ثابت (shops.code) — ده «كود المطعم».
--   - كل فرع ليه كود فرعي تحته (branches.code)، بيتكتب وقت التسطيب.
--   - المالك بيعمل حساب على الموقع: اسم، موبايل، اسم مستخدم، كلمة سر، إيميل.
--     الإيميل هو حساب Supabase Auth، ومنه بيتبعت كود استرجاع كلمة السر.
--   - المالك بيدخل بكود المطعم أو اسم المستخدم أو الإيميل، والجلسة بتفتح كل
--     فروع المطعم، مش الفروع اللي بنفس اسم المستخدم بس.
--   - بعد التسجيل الموقع بيسأله: عندك فروع تانية؟ يكتب كود المطعم فتظهر كل
--     فروعه على حسابه. ولو معندوش، بيربط بعدين من «المزيد».
--
-- اللي بيضيفه:
--   1) owner_accounts.user_id (ربط حساب الموقع بحساب Supabase Auth)
--   2) ترحيل: كل متجر ليه مالك -> حساب مالك بنفس الإيميل ونفس كلمة السر
--   3) owner_register / owner_sync_password
--   4) link_account_to_shop + owner_link_restaurant + dashboard_link_restaurant
--   5) dashboard_login_owner بيقبل اسم المستخدم أو الإيميل أو كود المطعم
--   6) dashboard_session_branch_ids بيفتح فروع المطعم كلها
--   7) dashboard_restaurant (كود المطعم وفروعه، لشاشة «المزيد»)
--   8) register_new_restaurant لتطبيق الفرع عند أول تشغيل (أول مطعم)
--   9) shops.device_ref — مفتاح تكرار عشان إعادة المحاولة ما تعملش مطعمين
--
-- القواعد اللي بيعتمد عليها:
--   - كود المطعم وكود الفرع مابيتغيّروش بعد الإنشاء. الكود الملزوق أو المكتوب
--     في ورقة ما بيتبدلش.
--   - كلمة السر مصدرها واحد: auth.users. حساب الموقع بينسخ بصمتها، فالدخول
--     بالإيميل والدخول باسم المستخدم أو بكود المطعم بيفضلوا نفس كلمة السر.
--   - الجلسة بتاعة الموقع هي اللي بتحكم القراءة، مش حساب Auth.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1) ربط حساب الموقع بحساب Supabase Auth
-- ----------------------------------------------------------------------------
alter table public.owner_accounts
  add column if not exists user_id uuid references auth.users (id) on delete cascade;

create unique index if not exists owner_accounts_user_unique
  on public.owner_accounts (user_id) where user_id is not null;

-- مفتاح تكرار لإنشاء المطعم من التطبيق: نفس الجهاز بيعيد المحاولة بنفس المفتاح
alter table public.shops add column if not exists device_ref text;

create unique index if not exists shops_device_ref_unique
  on public.shops (device_ref) where device_ref is not null;

-- ----------------------------------------------------------------------------
-- 2) ترحيل الحسابات الموجودة
--    كل متجر ليه مالك: اسم المستخدم = إيميله، وكلمة السر = نفس بصمة Auth،
--    فكلمة السر الحالية بتفضل شغالة زي ما هي.
-- ----------------------------------------------------------------------------
insert into public.owner_accounts (username, username_key, password_hash, shop_id, user_id)
select btrim(u.email),
       lower(btrim(u.email)),
       u.encrypted_password,
       s.id,
       u.id
from public.shops s
join auth.users u on u.id = s.owner_id
where coalesce(btrim(u.email), '') <> ''
on conflict do nothing;

-- حساب موجود بالفعل بنفس الاسم: بنربطه بمالك المتجر بدل ما نعمل حساب تاني
update public.owner_accounts a
   set user_id = u.id,
       shop_id = coalesce(a.shop_id, s.id),
       updated_at = now()
  from public.shops s
  join auth.users u on u.id = s.owner_id
 where a.user_id is null
   and a.username_key = lower(btrim(u.email));

-- ----------------------------------------------------------------------------
-- 3) تسجيل المالك بعد إنشاء حساب Auth
--    كلمة السر مش بتوصل هنا: بناخد بصمة Auth نفسها، فمفيش كلمتين سر.
--    p_password بتستخدم في حالة واحدة: استلام اسم مستخدم قديم اتعمل من جهاز
--    الفرع، عشان نعرف إن اللي بيسجل هو صاحبه.
-- ----------------------------------------------------------------------------
create or replace function public.owner_register(
  p_full_name text,
  p_mobile    text,
  p_username  text,
  p_password  text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := auth.uid();
  v_email   text;
  v_hash    text;
  v_name    text := btrim(coalesce(p_username, ''));
  v_key     text;
  v_account public.owner_accounts;
  v_shop    public.shops;
  v_taken   public.owner_accounts;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول' using errcode = '28000';
  end if;

  if length(v_name) < 3 then
    return jsonb_build_object('ok', false, 'error', 'اسم المستخدم لازم 3 حروف على الأقل');
  end if;

  if v_name !~ '^[A-Za-z0-9._@-]+$' then
    return jsonb_build_object('ok', false, 'error', 'اسم المستخدم بحروف إنجليزي وأرقام بس، من غير مسافات');
  end if;

  v_key := lower(v_name);

  select u.email, u.encrypted_password
    into v_email, v_hash
  from auth.users u
  where u.id = v_uid;

  if coalesce(btrim(v_email), '') = '' then
    raise exception 'الحساب ده مش عليه إيميل' using errcode = '22023';
  end if;

  select * into v_shop from public.shops s where s.owner_id = v_uid limit 1;

  select * into v_account from public.owner_accounts a where a.user_id = v_uid;

  if found then
    if v_account.username_key <> v_key then
      select * into v_taken
      from public.owner_accounts a
      where a.username_key = v_key and a.id <> v_account.id;

      if found then
        return jsonb_build_object('ok', false, 'error', 'اسم المستخدم ده محجوز. اختار اسم تاني.');
      end if;
    end if;

    update public.owner_accounts
       set username = v_name,
           username_key = v_key,
           password_hash = coalesce(v_hash, password_hash),
           shop_id = coalesce(shop_id, v_shop.id),
           updated_at = now()
     where id = v_account.id
     returning * into v_account;
  else
    select * into v_taken from public.owner_accounts a where a.username_key = v_key;

    if found then
      if v_taken.user_id is not null then
        return jsonb_build_object('ok', false, 'error', 'اسم المستخدم ده مربوط بحساب تاني. اختار اسم تاني.');
      end if;

      if v_taken.password_hash is not null
         and (coalesce(p_password, '') = ''
              or extensions.crypt(p_password, v_taken.password_hash) <> v_taken.password_hash) then
        return jsonb_build_object(
          'ok', false,
          'error', 'اسم المستخدم ده مستخدم بالفعل. لو هو حسابك، اكتب كلمة السر القديمة بتاعته؛ غير كده اختار اسم تاني.'
        );
      end if;

      update public.owner_accounts
         set user_id = v_uid,
             password_hash = coalesce(v_hash, v_taken.password_hash),
             shop_id = coalesce(v_taken.shop_id, v_shop.id),
             failed_count = 0,
             locked_until = null,
             updated_at = now()
       where id = v_taken.id
       returning * into v_account;
    else
      insert into public.owner_accounts (username, username_key, password_hash, shop_id, user_id)
      values (v_name, v_key, v_hash, v_shop.id, v_uid)
      returning * into v_account;
    end if;
  end if;

  insert into public.owner_profiles (user_id, full_name, mobile)
  values (
    v_uid,
    nullif(btrim(coalesce(p_full_name, '')), ''),
    nullif(btrim(coalesce(p_mobile, '')), '')
  )
  on conflict (user_id) do update
     set full_name = coalesce(excluded.full_name, public.owner_profiles.full_name),
         mobile = coalesce(excluded.mobile, public.owner_profiles.mobile),
         updated_at = now();

  return jsonb_build_object(
    'ok', true,
    'username', v_account.username,
    'email', v_email,
    'has_shop', v_account.shop_id is not null,
    'shop_id', v_account.shop_id,
    'shop_name', v_shop.name,
    'shop_code', v_shop.code
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 4) بعد تغيير كلمة السر من الإيميل: بصمة Auth بتتنسخ على حساب الموقع
--    عشان الدخول باسم المستخدم أو بكود المطعم يفضل شغال بنفس الكلمة الجديدة.
-- ----------------------------------------------------------------------------
create or replace function public.owner_sync_password()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid  uuid := auth.uid();
  v_hash text;
  v_rows integer;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول' using errcode = '28000';
  end if;

  select u.encrypted_password into v_hash from auth.users u where u.id = v_uid;

  if v_hash is null then
    return jsonb_build_object('ok', false, 'error', 'مفيش كلمة سر على الحساب ده');
  end if;

  update public.owner_accounts a
     set password_hash = v_hash,
         failed_count = 0,
         locked_until = null,
         updated_at = now()
   where a.user_id = v_uid;

  get diagnostics v_rows = row_count;

  return jsonb_build_object('ok', true, 'accounts', v_rows);
end;
$$;

-- ----------------------------------------------------------------------------
-- 5) ربط الحساب بمطعم بكود المطعم
--    الدالة الداخلية بتشتغل على حساب واحد بعينه، والاتنين اللي تحت بيوصلولها
--    إما بحساب Auth (بعد التسجيل) أو بجلسة الموقع (من «المزيد»).
-- ----------------------------------------------------------------------------
create or replace function public.link_account_to_shop(
  p_account_id uuid,
  p_code       text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account public.owner_accounts;
  v_shop    public.shops;
  v_branch  public.branches;
  v_other   uuid;
begin
  if p_account_id is null then
    return jsonb_build_object('ok', false, 'error', 'مفيش حساب');
  end if;

  if coalesce(btrim(p_code), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'اكتب كود المطعم');
  end if;

  select * into v_account from public.owner_accounts a where a.id = p_account_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'الحساب مش موجود');
  end if;

  -- كود المطعم الأول، وبعده كود أي فرع تحته (لو اللي معاه كود الفرع الرئيسي)
  select * into v_shop
  from public.shops s
  where upper(btrim(s.code)) = upper(btrim(p_code))
  limit 1;

  if not found then
    select b.* into v_branch
    from public.branches b
    where upper(coalesce(b.code, '')) = upper(btrim(p_code))
    limit 1;

    if found then
      select * into v_shop from public.shops s where s.id = v_branch.shop_id;
    end if;
  end if;

  if v_shop.id is null then
    return jsonb_build_object(
      'ok', false,
      'error', 'الكود ده مش كود مطعم ولا كود فرع. راجع الكود اللي ظهر في شاشة التسطيب.'
    );
  end if;

  if v_shop.owner_id is not null and v_shop.owner_id is distinct from v_account.user_id then
    return jsonb_build_object('ok', false, 'error', 'المطعم ده مربوط بحساب تاني.');
  end if;

  if v_account.shop_id is not null and v_account.shop_id <> v_shop.id then
    return jsonb_build_object('ok', false, 'error', 'حسابك مربوط بمطعم تاني بالفعل.');
  end if;

  if v_account.user_id is not null then
    select s.id into v_other
    from public.shops s
    where s.owner_id = v_account.user_id and s.id <> v_shop.id
    limit 1;

    if v_other is not null then
      return jsonb_build_object('ok', false, 'error', 'حسابك مربوط بمطعم تاني بالفعل.');
    end if;
  end if;

  update public.shops
     set owner_id = coalesce(v_account.user_id, owner_id),
         owner_email = coalesce(
           owner_email,
           (select u.email from auth.users u where u.id = v_account.user_id)
         )
   where id = v_shop.id
   returning * into v_shop;

  update public.owner_accounts
     set shop_id = v_shop.id,
         updated_at = now()
   where id = v_account.id;

  if v_account.user_id is not null then
    update public.branches b
       set owner_id = v_account.user_id
     where b.shop_id = v_shop.id
       and b.owner_id is null;
  end if;

  return jsonb_build_object(
    'ok', true,
    'shop_id', v_shop.id,
    'shop_name', v_shop.name,
    'shop_code', v_shop.code,
    'branches', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', b.id,
            'name', b.name,
            'code', b.code,
            'currency', b.currency,
            'last_seen_at', b.last_seen_at
          )
          order by b.created_at
        ),
        '[]'::jsonb
      )
      from public.branches b
      where b.shop_id = v_shop.id
    )
  );
end;
$$;

create or replace function public.owner_link_restaurant(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := auth.uid();
  v_account public.owner_accounts;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول' using errcode = '28000';
  end if;

  select * into v_account from public.owner_accounts a where a.user_id = v_uid;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'اعمل حسابك الأول، وبعدها اربط المطعم.');
  end if;

  return public.link_account_to_shop(v_account.id, p_code);
end;
$$;

create or replace function public.dashboard_link_restaurant(p_token text, p_code text)
returns jsonb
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

  if v_session.kind <> 'owner' then
    return jsonb_build_object('ok', false, 'error', 'الجلسة دي جلسة فرع. ادخل باسم المستخدم أو بكود المطعم.');
  end if;

  return public.link_account_to_shop(v_session.owner_account_id, p_code);
end;
$$;

-- ----------------------------------------------------------------------------
-- 6) المطعم وفروعه لشاشة «المزيد»
-- ----------------------------------------------------------------------------
create or replace function public.dashboard_restaurant(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.dashboard_sessions;
  v_account public.owner_accounts;
  v_shop    public.shops;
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

  if v_session.kind <> 'owner' then
    return jsonb_build_object('ok', true, 'linked', false, 'kind', 'branch');
  end if;

  select * into v_account from public.owner_accounts a where a.id = v_session.owner_account_id;

  if v_account.shop_id is null then
    return jsonb_build_object(
      'ok', true,
      'linked', false,
      'kind', 'owner',
      'username', v_account.username
    );
  end if;

  select * into v_shop from public.shops s where s.id = v_account.shop_id;

  return jsonb_build_object(
    'ok', true,
    'linked', true,
    'kind', 'owner',
    'username', v_account.username,
    'shop_id', v_shop.id,
    'shop_name', v_shop.name,
    'shop_code', v_shop.code,
    'branches', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', b.id,
            'name', b.name,
            'code', b.code,
            'currency', b.currency,
            'last_seen_at', b.last_seen_at
          )
          order by b.created_at
        ),
        '[]'::jsonb
      )
      from public.branches b
      where b.shop_id = v_shop.id
    )
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 7) دخول المالك: اسم المستخدم أو الإيميل أو كود المطعم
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
  v_account  public.owner_accounts;
  v_token    text;
  v_expires  timestamptz := now() + interval '12 hours';
  v_generic  text := 'اسم المستخدم أو كلمة السر غلط';
  v_branches integer;
  v_ip_until timestamptz;
  v_key      text;
  v_email    text;
  v_shop     public.shops;
begin
  if coalesce(btrim(p_username), '') = '' or coalesce(p_password, '') = '' then
    raise exception 'اسم المستخدم وكلمة السر مطلوبين' using errcode = '22023';
  end if;

  v_key := lower(btrim(p_username));

  -- محاولات كتير من نفس العنوان: بنرفض قبل أي فحص تاني.
  v_ip_until := public.dashboard_ip_blocked_until('owner', v_key);
  if v_ip_until is not null then
    return jsonb_build_object(
      'ok', false,
      'error', 'محاولات كتير غلط من الجهاز ده. جرّب تاني بعد شوية.',
      'retry_after', v_ip_until
    );
  end if;

  -- 1) اسم المستخدم
  select * into v_account
  from public.owner_accounts a
  where a.username_key = v_key;

  -- 2) كود المطعم
  if not found then
    select a.* into v_account
    from public.shops s
    join public.owner_accounts a on a.user_id = s.owner_id
    where upper(btrim(s.code)) = upper(btrim(p_username))
    limit 1;
  end if;

  -- 3) الإيميل
  if not found then
    select a.* into v_account
    from public.owner_accounts a
    join auth.users u on u.id = a.user_id
    where lower(btrim(u.email)) = v_key
    limit 1;
  end if;

  if not found then
    perform public.dashboard_note_failure('owner', v_key);
    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  if v_account.password_hash is null then
    return jsonb_build_object(
      'ok', false,
      'error', 'الحساب ده لسه ما اتظبطتلوش كلمة سر. اعمل حساب على الموقع أو غيّر كلمة السر من إعدادات جهاز الفرع.'
    );
  end if;

  -- قفل الحساب آخر حل: بيتفعّل بس بعد محاولات كتير من عناوين مختلفة،
  -- وعددها أكبر بكتير من أي حد بيكتب باسوره غلط.
  if v_account.locked_until is not null and v_account.locked_until > now() then
    return jsonb_build_object(
      'ok', false,
      'error', 'محاولات كتير غلط على الحساب ده. جرّب تاني بعد شوية.',
      'locked_until', v_account.locked_until
    );
  end if;

  if not public.dashboard_password_ok(p_password, v_account.password_hash) then
    perform public.dashboard_note_failure('owner', v_key);
    update public.owner_accounts
       set failed_count = case when failed_count + 1 >= 100 then 0 else failed_count + 1 end,
           locked_until = case when failed_count + 1 >= 100 then now() + interval '30 minutes' else locked_until end
     where id = v_account.id;
    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  perform public.dashboard_clear_failures('owner', v_key);

  update public.owner_accounts
     set failed_count = 0,
         locked_until = null,
         last_login_at = now()
   where id = v_account.id;

  v_token := public.dashboard_new_token();

  insert into public.dashboard_sessions (kind, owner_account_id, token_hash, expires_at)
  values ('owner', v_account.id, encode(extensions.digest(v_token, 'sha256'), 'hex'), v_expires);

  delete from public.dashboard_sessions
  where owner_account_id = v_account.id
    and expires_at < now() - interval '7 days';

  select count(*) into v_branches
  from public.branches b
  where b.shop_id = v_account.shop_id
     or lower(btrim(coalesce(b.owner_username, ''))) = v_account.username_key
     or exists (
       select 1 from public.owner_branch_links l
       where l.owner_account_id = v_account.id and l.branch_id = b.id
     );

  select u.email into v_email from auth.users u where u.id = v_account.user_id;

  select * into v_shop from public.shops s where s.id = v_account.shop_id;

  return jsonb_build_object(
    'ok', true,
    'kind', 'owner',
    'token', v_token,
    'expires_at', v_expires,
    'username', v_account.username,
    'email', v_email,
    'shop_name', v_shop.name,
    'shop_code', v_shop.code,
    'branches', v_branches
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 8) فروع الجلسة: فروع المطعم كلها، أو الفروع اللي بنفس اسم المستخدم
--    (الاسم لوحده فضل شغال للفروع اللي اتسجلت قبل كود المطعم)
-- ----------------------------------------------------------------------------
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
    where b.shop_id = a.shop_id
       or lower(btrim(coalesce(b.owner_username, ''))) = a.username_key
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 9) معلومات الجلسة: بتضيف كود المطعم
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
  v_shop    public.shops;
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
    select * into v_shop from public.shops s where s.id = v_account.shop_id;

    return jsonb_build_object(
      'ok', true,
      'kind', 'owner',
      'username', v_account.username,
      'shop_name', v_shop.name,
      'shop_code', v_shop.code,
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
-- 10) أول مطعم من تطبيق الفرع عند أول تشغيل
--     التطبيق بيدخل بمفتاح anon، فمفيش حساب. الحماية: حد للمحاولات من نفس
--     العنوان، وكود فرع مش مستخدم، ومفتاح تكرار (p_device_ref) عشان إعادة
--     المحاولة بعد انقطاع الشبكة ما تعملش مطعم تاني.
-- ----------------------------------------------------------------------------
create or replace function public.register_new_restaurant(
  p_restaurant_name text,
  p_branch_name     text,
  p_branch_code     text,
  p_currency        text default 'EGP',
  p_timezone        text default 'Africa/Cairo',
  p_device_ref      text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_name   text := btrim(coalesce(p_restaurant_name, ''));
  v_branch text := btrim(coalesce(p_branch_name, ''));
  v_code   text := upper(nullif(btrim(coalesce(p_branch_code, '')), ''));
  v_cur    text := upper(coalesce(nullif(btrim(p_currency), ''), 'EGP'));
  v_ref    text := nullif(btrim(coalesce(p_device_ref, '')), '');
  v_shop   public.shops;
  v_row    public.branches;
  v_slug   text;
begin
  if v_name = '' then
    raise exception 'اسم المطعم مطلوب' using errcode = '22023';
  end if;

  if v_branch = '' then
    raise exception 'اسم الفرع مطلوب' using errcode = '22023';
  end if;

  if v_code is null then
    raise exception 'كود الفرع مطلوب' using errcode = '22023';
  end if;

  if v_cur not in ('EGP', 'SAR') then
    raise exception 'العملة لازم تكون EGP أو SAR' using errcode = '22023';
  end if;

  -- إعادة محاولة لنفس الجهاز: بنرجّع نفس المطعم بدل ما نعمل واحد تاني.
  if v_ref is not null then
    select * into v_shop from public.shops s where s.device_ref = v_ref;

    if found then
      select * into v_row
      from public.branches b
      where b.shop_id = v_shop.id
      order by b.created_at
      limit 1;

      return jsonb_build_object(
        'ok', true,
        'existing', true,
        'shop_id', v_shop.id,
        'shop_name', v_shop.name,
        'shop_code', v_shop.code,
        'branch_id', v_row.id,
        'branch_name', v_row.name,
        'branch_code', v_row.code,
        'currency', v_row.currency,
        'ingest_key', v_row.ingest_key,
        'menu_slug', public.ensure_menu_slug(v_row.id),
        'menu_url', public.menu_url(public.ensure_menu_slug(v_row.id))
      );
    end if;
  end if;

  if not public.rate_ok(coalesce(public.request_ip(), '0.0.0.0'), 'new_restaurant', 5, 3600) then
    raise exception 'محاولات كتير من الجهاز ده. جرّب تاني بعد شوية.' using errcode = '22023';
  end if;

  if exists (select 1 from public.branches b where upper(coalesce(b.code, '')) = v_code) then
    return jsonb_build_object('ok', false, 'error', 'كود الفرع ده مستخدم قبل كده. اختار كود تاني.');
  end if;

  insert into public.shops (name, device_ref)
  values (v_name, v_ref)
  returning * into v_shop;

  insert into public.branches (shop_id, name, code, currency, timezone)
  values (
    v_shop.id,
    v_branch,
    v_code,
    v_cur,
    coalesce(nullif(btrim(p_timezone), ''), 'Africa/Cairo')
  )
  returning * into v_row;

  v_slug := public.ensure_menu_slug(v_row.id);

  return jsonb_build_object(
    'ok', true,
    'existing', false,
    'shop_id', v_shop.id,
    'shop_name', v_shop.name,
    'shop_code', v_shop.code,
    'branch_id', v_row.id,
    'branch_name', v_row.name,
    'branch_code', v_row.code,
    'currency', v_row.currency,
    'ingest_key', v_row.ingest_key,
    'menu_slug', v_slug,
    'menu_url', public.menu_url(v_slug)
  );
end;
$$;


-- ----------------------------------------------------------------------------
-- 13) استرجاع كلمة السر من الجهاز الرئيسي (من غير إيميل)
--     المالك بيكتب إيميله أو اسم المستخدم أو كود المطعم على الموقع، والطلب
--     بيوصل للجهاز الرئيسي: أول فرع في المطعم، الجهاز المعتمد عليه. صاحب
--     المطعم بيكتب كلمة السر الجديدة هناك، وبتشتغل على الموقع على طول.
-- ----------------------------------------------------------------------------
create table if not exists public.owner_password_resets (
  id               uuid primary key default gen_random_uuid(),
  owner_account_id uuid not null references public.owner_accounts (id) on delete cascade,
  shop_id          uuid references public.shops (id) on delete cascade,
  branch_id        uuid references public.branches (id) on delete set null,
  asked_text       text,
  asked_ip         text,
  state            text not null default 'pending'
                     check (state in ('pending', 'done', 'canceled', 'expired')),
  created_at       timestamptz not null default now(),
  expires_at       timestamptz not null default now() + interval '24 hours',
  done_at          timestamptz,
  done_from_machine text
);

create index if not exists owner_password_resets_branch_idx
  on public.owner_password_resets (branch_id, state, created_at desc);
create index if not exists owner_password_resets_account_idx
  on public.owner_password_resets (owner_account_id, state, created_at desc);

alter table public.owner_password_resets enable row level security;
-- مفيش أي policy: الطلبات بتتقرا وتتكتب من الدوال بس.

-- الجهاز الرئيسي: أول فرع اتعمل في المطعم
create or replace function public.shop_main_branch(p_shop_id uuid)
returns public.branches
language sql
stable
security definer
set search_path = ''
as $$
  select b.*
  from public.branches b
  where b.shop_id = p_shop_id
  order by b.created_at
  limit 1
$$;

-- حساب واحد من أي حاجة المالك بيعرفها: اسم المستخدم، الإيميل، أو كود المطعم
create or replace function public.resolve_owner_account(p_identifier text)
returns public.owner_accounts
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_key     text := lower(btrim(coalesce(p_identifier, '')));
  v_account public.owner_accounts;
begin
  if v_key = '' then
    return null;
  end if;

  select * into v_account from public.owner_accounts a where a.username_key = v_key;
  if found then
    return v_account;
  end if;

  select a.* into v_account
  from public.shops s
  join public.owner_accounts a on a.user_id = s.owner_id
  where upper(btrim(s.code)) = upper(btrim(p_identifier))
  limit 1;
  if found then
    return v_account;
  end if;

  select a.* into v_account
  from public.owner_accounts a
  join auth.users u on u.id = a.user_id
  where lower(btrim(u.email)) = v_key
  limit 1;

  return v_account;
end;
$$;

-- الموقع بيبعت الطلب
create or replace function public.owner_reset_request(p_identifier text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account public.owner_accounts;
  v_branch  public.branches;
  v_pending public.owner_password_resets;
  v_ip      text := coalesce(public.request_ip(), '0.0.0.0');
begin
  if coalesce(btrim(p_identifier), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'اكتب إيميلك أو اسم المستخدم');
  end if;

  if not public.rate_ok(v_ip, 'owner_reset', 5, 3600) then
    return jsonb_build_object('ok', false, 'error', 'طلبات كتير من الجهاز ده. جرّب تاني بعد شوية.');
  end if;

  v_account := public.resolve_owner_account(p_identifier);

  if v_account.id is null then
    return jsonb_build_object('ok', false, 'error', 'مفيش حساب بالبيانات دي. راجع الإيميل أو اسم المستخدم.');
  end if;

  if v_account.shop_id is null then
    return jsonb_build_object(
      'ok', false,
      'error', 'الحساب ده لسه مش مربوط بمطعم، فمفيش جهاز يستقبل الطلب. اربط المطعم الأول أو غيّر كلمة السر من إعدادات جهاز الفرع.'
    );
  end if;

  v_branch := public.shop_main_branch(v_account.shop_id);

  if v_branch.id is null or v_branch.approved_machine_id is null then
    return jsonb_build_object(
      'ok', false,
      'no_device', true,
      'error', 'المطعم لسه مالوش جهاز رئيسي معتمد، فمفيش جهاز يغيّر منه كلمة السر. افتح تطبيق الكاشير على الجهاز الرئيسي واعتمده، وبعدها اطلب تاني.'
    );
  end if;

  select * into v_pending
  from public.owner_password_resets r
  where r.owner_account_id = v_account.id
    and r.state = 'pending'
    and r.expires_at > now()
  order by r.created_at desc
  limit 1;

  if found then
    return jsonb_build_object(
      'ok', true,
      'existing', true,
      'request_id', v_pending.id,
      'branch_name', v_branch.name,
      'device_label', v_branch.approved_machine_label,
      'expires_at', v_pending.expires_at
    );
  end if;

  insert into public.owner_password_resets (owner_account_id, shop_id, branch_id, asked_text, asked_ip)
  values (v_account.id, v_account.shop_id, v_branch.id, btrim(p_identifier), v_ip)
  returning * into v_pending;

  return jsonb_build_object(
    'ok', true,
    'existing', false,
    'request_id', v_pending.id,
    'branch_name', v_branch.name,
    'device_label', v_branch.approved_machine_label,
    'expires_at', v_pending.expires_at
  );
end;
$$;

-- الموقع بيسأل: الجهاز نفّذ الطلب؟
create or replace function public.owner_reset_state(p_request_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row public.owner_password_resets;
begin
  select * into v_row from public.owner_password_resets r where r.id = p_request_id;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'الطلب مش موجود');
  end if;

  if v_row.state = 'pending' and v_row.expires_at <= now() then
    update public.owner_password_resets set state = 'expired' where id = v_row.id;
    v_row.state := 'expired';
  end if;

  return jsonb_build_object('ok', true, 'state', v_row.state, 'done_at', v_row.done_at);
end;
$$;

-- الجهاز بيسأل عن الطلبات اللي مستنياها
create or replace function public.branch_password_resets(
  p_branch_id  uuid,
  p_ingest_key text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch public.branches;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'الفرع أو المفتاح غلط' using errcode = '28000';
  end if;

  update public.owner_password_resets r
     set state = 'expired'
   where r.branch_id = v_branch.id
     and r.state = 'pending'
     and r.expires_at <= now();

  return coalesce((
    select jsonb_agg(
             jsonb_build_object(
               'id', r.id,
               'username', a.username,
               'asked_text', r.asked_text,
               'asked_at', r.created_at,
               'expires_at', r.expires_at
             )
             order by r.created_at
           )
    from public.owner_password_resets r
    join public.owner_accounts a on a.id = r.owner_account_id
    where r.branch_id = v_branch.id
      and r.state = 'pending'
  ), '[]'::jsonb);
end;
$$;

-- الجهاز الرئيسي: كلمة سر المالك اللي بتتكتب في إعدادات الجهاز هي كلمة السر
-- على الموقع. مفيش شاشة استعادة منفصلة: أول ما كلمة السر تتغير على الفرع
-- الرئيسي، بتنسخ لحساب المالك على الموقع ولحساب Auth، والطلب المعلّق بيتقفل.
create or replace function public.sync_owner_password_from_main_branch()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account public.owner_accounts;
begin
  if new.login_password_hash is null
     or new.login_password_hash is not distinct from old.login_password_hash then
    return new;
  end if;

  -- الفرع الرئيسي بس: أول فرع اتعمل في المطعم
  if exists (
    select 1
    from public.branches b
    where b.shop_id = new.shop_id
      and b.id <> new.id
      and b.created_at < new.created_at
  ) then
    return new;
  end if;

  select * into v_account
  from public.owner_accounts a
  where a.shop_id = new.shop_id
  order by a.created_at
  limit 1;

  if not found then
    return new;
  end if;

  update public.owner_accounts
     set password_hash = new.login_password_hash,
         failed_count = 0,
         locked_until = null,
         updated_at = now()
   where id = v_account.id;

  if v_account.user_id is not null then
    update auth.users
       set encrypted_password = new.login_password_hash,
           updated_at = now()
     where id = v_account.user_id;
  end if;

  update public.dashboard_sessions
     set revoked_at = now()
   where owner_account_id = v_account.id
     and revoked_at is null;

  update public.owner_password_resets
     set state = 'done',
         done_at = now(),
         done_from_machine = new.approved_machine_id
   where owner_account_id = v_account.id
     and state = 'pending';

  return new;
end;
$$;

drop trigger if exists branches_owner_password_sync on public.branches;
create trigger branches_owner_password_sync
  after update of login_password_hash on public.branches
  for each row execute function public.sync_owner_password_from_main_branch();


-- ----------------------------------------------------------------------------
-- 14) كود الفرع: ربط فرع واحد من غير ما يفتح باقي المطعم
--     كود المطعم بيفتح كل فروعه. كود الفرع بيفتح الفرع ده لوحده تحت نفس
--     الحساب، والفرع بيتسجل في owner_branch_links.
-- ----------------------------------------------------------------------------
create table if not exists public.owner_branch_links (
  owner_account_id uuid not null references public.owner_accounts (id) on delete cascade,
  branch_id        uuid not null references public.branches (id) on delete cascade,
  created_at       timestamptz not null default now(),
  primary key (owner_account_id, branch_id)
);

alter table public.owner_branch_links enable row level security;
-- مفيش أي policy: الجدول بيتقرا ويتكتب من الدوال بس.

create or replace function public.link_account_to_shop(
  p_account_id uuid,
  p_code       text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account public.owner_accounts;
  v_shop    public.shops;
  v_branch  public.branches;
  v_other   uuid;
  v_shop_of text;
begin
  if p_account_id is null then
    return jsonb_build_object('ok', false, 'error', 'مفيش حساب');
  end if;

  if coalesce(btrim(p_code), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'اكتب كود المطعم أو كود الفرع');
  end if;

  select * into v_account from public.owner_accounts a where a.id = p_account_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'الحساب مش موجود');
  end if;

  -- 1) كود المطعم: كل الفروع
  select * into v_shop
  from public.shops s
  where upper(btrim(s.code)) = upper(btrim(p_code))
  limit 1;

  if found then
    if v_shop.owner_id is not null and v_shop.owner_id is distinct from v_account.user_id then
      return jsonb_build_object('ok', false, 'error', 'المطعم ده مربوط بحساب تاني.');
    end if;

    if v_account.shop_id is not null and v_account.shop_id <> v_shop.id then
      return jsonb_build_object('ok', false, 'error', 'حسابك مربوط بمطعم تاني بالفعل.');
    end if;

    if v_account.user_id is not null then
      select s.id into v_other
      from public.shops s
      where s.owner_id = v_account.user_id and s.id <> v_shop.id
      limit 1;

      if v_other is not null then
        return jsonb_build_object('ok', false, 'error', 'حسابك مربوط بمطعم تاني بالفعل.');
      end if;
    end if;

    update public.shops
       set owner_id = coalesce(v_account.user_id, owner_id),
           owner_email = coalesce(
             owner_email,
             (select u.email from auth.users u where u.id = v_account.user_id)
           )
     where id = v_shop.id
     returning * into v_shop;

    update public.owner_accounts
       set shop_id = v_shop.id,
           updated_at = now()
     where id = v_account.id;

    if v_account.user_id is not null then
      update public.branches b
         set owner_id = v_account.user_id
       where b.shop_id = v_shop.id
         and b.owner_id is null;
    end if;

    return jsonb_build_object(
      'ok', true,
      'scope', 'shop',
      'shop_id', v_shop.id,
      'shop_name', v_shop.name,
      'shop_code', v_shop.code,
      'branches', (
        select coalesce(
          jsonb_agg(
            jsonb_build_object(
              'id', b.id,
              'name', b.name,
              'code', b.code,
              'currency', b.currency,
              'last_seen_at', b.last_seen_at
            )
            order by b.created_at
          ),
          '[]'::jsonb
        )
        from public.branches b
        where b.shop_id = v_shop.id
      )
    );
  end if;

  -- 2) كود فرع: الفرع ده لوحده
  select * into v_branch
  from public.branches b
  where upper(coalesce(b.code, '')) = upper(btrim(p_code))
  limit 1;

  if not found then
    return jsonb_build_object(
      'ok', false,
      'error', 'الكود ده مش كود مطعم ولا كود فرع. راجع الكود اللي ظهر في شاشة التسطيب.'
    );
  end if;

  if v_branch.owner_id is not null and v_branch.owner_id is distinct from v_account.user_id then
    return jsonb_build_object('ok', false, 'error', 'الفرع ده مربوط بحساب تاني.');
  end if;

  insert into public.owner_branch_links (owner_account_id, branch_id)
  values (v_account.id, v_branch.id)
  on conflict do nothing;

  if v_account.user_id is not null then
    update public.branches b
       set owner_id = v_account.user_id
     where b.id = v_branch.id
       and b.owner_id is null;
  end if;

  select s.name into v_shop_of from public.shops s where s.id = v_branch.shop_id;

  return jsonb_build_object(
    'ok', true,
    'scope', 'branch',
    'shop_name', v_shop_of,
    'branch', jsonb_build_object(
      'id', v_branch.id,
      'name', v_branch.name,
      'code', v_branch.code,
      'currency', v_branch.currency
    ),
    'branches', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', b.id,
            'name', b.name,
            'code', b.code,
            'currency', b.currency,
            'last_seen_at', b.last_seen_at
          )
          order by b.created_at
        ),
        '[]'::jsonb
      )
      from public.branches b
      where b.shop_id = v_account.shop_id
         or lower(btrim(coalesce(b.owner_username, ''))) = v_account.username_key
         or exists (
           select 1 from public.owner_branch_links l
           where l.owner_account_id = v_account.id and l.branch_id = b.id
         )
    )
  );
end;
$$;

-- فروع الجلسة: فروع المطعم، أو الفروع اللي بنفس اسم المستخدم، أو الفروع
-- اللي اتضافت بكود الفرع.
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
    where b.shop_id = a.shop_id
       or lower(btrim(coalesce(b.owner_username, ''))) = a.username_key
       or exists (
         select 1 from public.owner_branch_links l
         where l.owner_account_id = a.id and l.branch_id = b.id
       )
  );
end;
$$;

-- استعادة كلمة السر: لو الحساب مربوط بفرع بس، الطلب بيروح لمطعم الفرع ده
create or replace function public.owner_reset_request(p_identifier text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account public.owner_accounts;
  v_shop_id uuid;
  v_branch  public.branches;
  v_pending public.owner_password_resets;
  v_ip      text := coalesce(public.request_ip(), '0.0.0.0');
begin
  if coalesce(btrim(p_identifier), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'اكتب إيميلك أو اسم المستخدم');
  end if;

  if not public.rate_ok(v_ip, 'owner_reset', 5, 3600) then
    return jsonb_build_object('ok', false, 'error', 'طلبات كتير من الجهاز ده. جرّب تاني بعد شوية.');
  end if;

  v_account := public.resolve_owner_account(p_identifier);

  if v_account.id is null then
    return jsonb_build_object('ok', false, 'error', 'مفيش حساب بالبيانات دي. راجع الإيميل أو اسم المستخدم.');
  end if;

  v_shop_id := v_account.shop_id;

  if v_shop_id is null then
    select b.shop_id into v_shop_id
    from public.owner_branch_links l
    join public.branches b on b.id = l.branch_id
    where l.owner_account_id = v_account.id
    order by l.created_at
    limit 1;
  end if;

  if v_shop_id is null then
    return jsonb_build_object(
      'ok', false,
      'error', 'الحساب ده لسه مش مربوط بمطعم، فمفيش جهاز يستقبل الطلب. اربط المطعم الأول أو غيّر كلمة السر من إعدادات جهاز الفرع.'
    );
  end if;

  v_branch := public.shop_main_branch(v_shop_id);

  if v_branch.id is null or v_branch.approved_machine_id is null then
    return jsonb_build_object(
      'ok', false,
      'no_device', true,
      'error', 'المطعم لسه مالوش جهاز رئيسي معتمد، فمفيش جهاز يغيّر منه كلمة السر. افتح تطبيق الكاشير على الجهاز الرئيسي واعتمده، وبعدها اطلب تاني.'
    );
  end if;

  select * into v_pending
  from public.owner_password_resets r
  where r.owner_account_id = v_account.id
    and r.state = 'pending'
    and r.expires_at > now()
  order by r.created_at desc
  limit 1;

  if found then
    return jsonb_build_object(
      'ok', true,
      'existing', true,
      'request_id', v_pending.id,
      'branch_name', v_branch.name,
      'device_label', v_branch.approved_machine_label,
      'expires_at', v_pending.expires_at
    );
  end if;

  insert into public.owner_password_resets (owner_account_id, shop_id, branch_id, asked_text, asked_ip)
  values (v_account.id, v_shop_id, v_branch.id, btrim(p_identifier), v_ip)
  returning * into v_pending;

  return jsonb_build_object(
    'ok', true,
    'existing', false,
    'request_id', v_pending.id,
    'branch_name', v_branch.name,
    'device_label', v_branch.approved_machine_label,
    'expires_at', v_pending.expires_at
  );
end;
$$;


-- ----------------------------------------------------------------------------
-- 15) إضافة فرع بكودين: كود المطعم + كود الفرع
--     كود المطعم بيعرّف المطعم، وكود الفرع بيعرّف الفرع الواحد تحته. الاتنين
--     مطلوبين، ومفيش تخمين: الفرع لازم يكون فعلًا تحت المطعم ده.
-- ----------------------------------------------------------------------------
create or replace function public.link_account_to_branch(
  p_account_id  uuid,
  p_shop_code   text,
  p_branch_code text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account public.owner_accounts;
  v_shop    public.shops;
  v_branch  public.branches;
begin
  if p_account_id is null then
    return jsonb_build_object('ok', false, 'error', 'مفيش حساب');
  end if;

  if coalesce(btrim(p_shop_code), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'اكتب كود المطعم');
  end if;

  if coalesce(btrim(p_branch_code), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'اكتب كود الفرع');
  end if;

  select * into v_account from public.owner_accounts a where a.id = p_account_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'الحساب مش موجود');
  end if;

  select * into v_shop
  from public.shops s
  where upper(btrim(s.code)) = upper(btrim(p_shop_code))
  limit 1;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'كود المطعم غلط. راجع الكود اللي ظهر في شاشة التسطيب.');
  end if;

  select * into v_branch
  from public.branches b
  where b.shop_id = v_shop.id
    and upper(coalesce(b.code, '')) = upper(btrim(p_branch_code))
  limit 1;

  if not found then
    return jsonb_build_object(
      'ok', false,
      'error', 'الفرع ده مش تحت المطعم ده. راجع كود الفرع، أو اكتب كود المطعم اللي الفرع اتسطب تحته.'
    );
  end if;

  if v_branch.owner_id is not null and v_branch.owner_id is distinct from v_account.user_id then
    return jsonb_build_object('ok', false, 'error', 'الفرع ده مربوط بحساب تاني.');
  end if;

  insert into public.owner_branch_links (owner_account_id, branch_id)
  values (v_account.id, v_branch.id)
  on conflict do nothing;

  if v_account.user_id is not null then
    update public.branches b
       set owner_id = v_account.user_id
     where b.id = v_branch.id
       and b.owner_id is null;
  end if;

  return jsonb_build_object(
    'ok', true,
    'scope', 'branch',
    'shop_id', v_shop.id,
    'shop_name', v_shop.name,
    'shop_code', v_shop.code,
    'branch', jsonb_build_object(
      'id', v_branch.id,
      'name', v_branch.name,
      'code', v_branch.code,
      'currency', v_branch.currency
    ),
    'branches', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', b.id,
            'name', b.name,
            'code', b.code,
            'currency', b.currency,
            'last_seen_at', b.last_seen_at
          )
          order by b.created_at
        ),
        '[]'::jsonb
      )
      from public.branches b
      where b.shop_id = v_account.shop_id
         or lower(btrim(coalesce(b.owner_username, ''))) = v_account.username_key
         or exists (
           select 1 from public.owner_branch_links l
           where l.owner_account_id = v_account.id and l.branch_id = b.id
         )
    )
  );
end;
$$;

create or replace function public.dashboard_link_branch(
  p_token       text,
  p_shop_code   text,
  p_branch_code text
)
returns jsonb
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

  if v_session.kind <> 'owner' then
    return jsonb_build_object('ok', false, 'error', 'الجلسة دي جلسة فرع. ادخل بحساب المالك.');
  end if;

  return public.link_account_to_branch(v_session.owner_account_id, p_shop_code, p_branch_code);
end;
$$;

create or replace function public.owner_link_branch(
  p_shop_code   text,
  p_branch_code text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := auth.uid();
  v_account public.owner_accounts;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول' using errcode = '28000';
  end if;

  select * into v_account from public.owner_accounts a where a.user_id = v_uid;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'اعمل حسابك الأول، وبعدها ضيف الفرع.');
  end if;

  return public.link_account_to_branch(v_account.id, p_shop_code, p_branch_code);
end;
$$;


-- ----------------------------------------------------------------------------
-- 16) استلام فرع بحساب جديد بكود المطعم + كود الفرع
--     لو المالك نسي حسابه خالص وعمل حساب جديد، الكودين بيعيدوا الفرع للحساب
--     الجديد: ملكية الفرع بتتنقل، والروابط القديمة بتتشال. الكودين مع بعض هما
--     الإثبات — كود الفرع بيتولد في التطبيق وصاحبه بس اللي شايفه.
-- ----------------------------------------------------------------------------
create or replace function public.link_account_to_branch(
  p_account_id  uuid,
  p_shop_code   text,
  p_branch_code text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account public.owner_accounts;
  v_shop    public.shops;
  v_branch  public.branches;
begin
  if p_account_id is null then
    return jsonb_build_object('ok', false, 'error', 'مفيش حساب');
  end if;

  if coalesce(btrim(p_shop_code), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'اكتب كود المطعم');
  end if;

  if coalesce(btrim(p_branch_code), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'اكتب كود الفرع');
  end if;

  select * into v_account from public.owner_accounts a where a.id = p_account_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'الحساب مش موجود');
  end if;

  select * into v_shop
  from public.shops s
  where upper(btrim(s.code)) = upper(btrim(p_shop_code))
  limit 1;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'كود المطعم غلط. راجع الكود اللي ظهر في شاشة التسطيب.');
  end if;

  select * into v_branch
  from public.branches b
  where b.shop_id = v_shop.id
    and upper(coalesce(b.code, '')) = upper(btrim(p_branch_code))
  limit 1;

  if not found then
    return jsonb_build_object(
      'ok', false,
      'error', 'الفرع ده مش تحت المطعم ده. راجع كود الفرع، أو اكتب كود المطعم اللي الفرع اتسطب تحته.'
    );
  end if;

  -- الكودين صح: الفرع بيتنقل للحساب ده، وأي ربط قديم للفرع بيتشال.
  update public.branches b
     set owner_id = v_account.user_id
   where b.id = v_branch.id
     and v_account.user_id is not null
     and b.owner_id is distinct from v_account.user_id;

  delete from public.owner_branch_links l
   where l.branch_id = v_branch.id
     and l.owner_account_id <> v_account.id;

  insert into public.owner_branch_links (owner_account_id, branch_id)
  values (v_account.id, v_branch.id)
  on conflict do nothing;

  return jsonb_build_object(
    'ok', true,
    'scope', 'branch',
    'shop_id', v_shop.id,
    'shop_name', v_shop.name,
    'shop_code', v_shop.code,
    'branch', jsonb_build_object(
      'id', v_branch.id,
      'name', v_branch.name,
      'code', v_branch.code,
      'currency', v_branch.currency
    ),
    'branches', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', b.id,
            'name', b.name,
            'code', b.code,
            'currency', b.currency,
            'last_seen_at', b.last_seen_at
          )
          order by b.created_at
        ),
        '[]'::jsonb
      )
      from public.branches b
      where b.shop_id = v_account.shop_id
         or lower(btrim(coalesce(b.owner_username, ''))) = v_account.username_key
         or exists (
           select 1 from public.owner_branch_links l
           where l.owner_account_id = v_account.id and l.branch_id = b.id
         )
    )
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 17) تغيير كلمة السر من داخل الموقع
--     المالك بيكتب كلمة السر الحالية والجديدة. الاتنين بيتحدثوا: حساب الموقع
--     وحساب Auth، فالدخول بكود المطعم أو الاسم أو الإيميل بيفضل بكلمة واحدة.
--     باقي جلسات الحساب بتتلغي، والجلسة اللي بيعمل منها التغيير بتفضل شغالة.
-- ----------------------------------------------------------------------------
create or replace function public.dashboard_change_password(
  p_token        text,
  p_current      text,
  p_new          text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.dashboard_sessions;
  v_account public.owner_accounts;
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

  if v_session.kind <> 'owner' then
    return jsonb_build_object('ok', false, 'error', 'الجلسة دي جلسة فرع. ادخل بحساب المالك.');
  end if;

  if length(coalesce(p_new, '')) < 8 then
    return jsonb_build_object('ok', false, 'error', 'كلمة السر الجديدة لازم 8 حروف على الأقل');
  end if;

  if p_new = p_current then
    return jsonb_build_object('ok', false, 'error', 'كلمة السر الجديدة زي القديمة. اكتب واحدة تانية.');
  end if;

  select * into v_account from public.owner_accounts a where a.id = v_session.owner_account_id;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'الحساب مش موجود');
  end if;

  if v_account.password_hash is null then
    return jsonb_build_object('ok', false, 'error', 'الحساب ده لسه ما اتظبطتلوش كلمة سر.');
  end if;

  if not public.dashboard_password_ok(p_current, v_account.password_hash) then
    perform public.dashboard_note_failure('owner', v_account.username_key);
    return jsonb_build_object('ok', false, 'error', 'كلمة السر الحالية غلط');
  end if;

  perform public.dashboard_clear_failures('owner', v_account.username_key);

  update public.owner_accounts
     set password_hash = extensions.crypt(p_new, extensions.gen_salt('bf')),
         failed_count = 0,
         locked_until = null,
         updated_at = now()
   where id = v_account.id;

  if v_account.user_id is not null then
    update auth.users
       set encrypted_password = extensions.crypt(p_new, extensions.gen_salt('bf')),
           updated_at = now()
     where id = v_account.user_id;
  end if;

  -- باقي الأجهزة بتخرج، والجهاز ده بيفضل داخل
  update public.dashboard_sessions
     set revoked_at = now()
   where owner_account_id = v_account.id
     and revoked_at is null
     and id <> v_session.id;

  return jsonb_build_object('ok', true, 'changed_at', now());
end;
$$;


-- ----------------------------------------------------------------------------
-- 18) عنوان الموقع في الإعدادات
--     menu_url (12) وtable_url (8) بيقروا app_settings.public_site_url. لو الصف
--     ده مش موجود، الرابط بيرجع فاضي، والتطبيق يقول «صفحة المنيو مش متظبطة»
--     حتى لو المنيو منشور. الصف بيتحط مرة واحدة، وما بيغطيش قيمة موجودة.
-- ----------------------------------------------------------------------------
insert into public.app_settings (key, value)
values ('public_site_url', 'https://egsoft.pages.dev')
on conflict (key) do nothing;

-- ----------------------------------------------------------------------------
-- 11) الصلاحيات
-- ----------------------------------------------------------------------------
revoke all on function public.owner_register(text, text, text, text) from public;
revoke all on function public.owner_register(text, text, text, text) from anon;
grant execute on function public.owner_register(text, text, text, text) to authenticated;

revoke all on function public.owner_sync_password() from public;
revoke all on function public.owner_sync_password() from anon;
grant execute on function public.owner_sync_password() to authenticated;

revoke all on function public.owner_link_restaurant(text) from public;
revoke all on function public.owner_link_restaurant(text) from anon;
grant execute on function public.owner_link_restaurant(text) to authenticated;

revoke all on function public.dashboard_change_password(text, text, text) from public;
grant execute on function public.dashboard_change_password(text, text, text) to anon, authenticated;

revoke all on function public.dashboard_link_branch(text, text, text) from public;
grant execute on function public.dashboard_link_branch(text, text, text) to anon, authenticated;

revoke all on function public.owner_link_branch(text, text) from public;
revoke all on function public.owner_link_branch(text, text) from anon;
grant execute on function public.owner_link_branch(text, text) to authenticated;

revoke all on function public.link_account_to_branch(uuid, text, text) from public;
revoke all on function public.link_account_to_branch(uuid, text, text) from anon;
revoke all on function public.link_account_to_branch(uuid, text, text) from authenticated;

revoke all on function public.link_account_to_shop(uuid, text) from public;
revoke all on function public.link_account_to_shop(uuid, text) from anon;
revoke all on function public.link_account_to_shop(uuid, text) from authenticated;

revoke all on function public.dashboard_link_restaurant(text, text) from public;
grant execute on function public.dashboard_link_restaurant(text, text) to anon, authenticated;

revoke all on function public.dashboard_restaurant(text) from public;
grant execute on function public.dashboard_restaurant(text) to anon, authenticated;

revoke all on function public.dashboard_login_owner(text, text) from public;
grant execute on function public.dashboard_login_owner(text, text) to anon, authenticated;

revoke all on function public.register_new_restaurant(text, text, text, text, text, text) from public;
grant execute on function public.register_new_restaurant(text, text, text, text, text, text) to anon, authenticated;

revoke all on function public.owner_reset_request(text) from public;
grant execute on function public.owner_reset_request(text) to anon, authenticated;

revoke all on function public.owner_reset_state(uuid) from public;
grant execute on function public.owner_reset_state(uuid) to anon, authenticated;

revoke all on function public.branch_password_resets(uuid, text) from public;
grant execute on function public.branch_password_resets(uuid, text) to anon, authenticated;

revoke all on function public.resolve_owner_account(text) from public;
revoke all on function public.resolve_owner_account(text) from anon;
revoke all on function public.resolve_owner_account(text) from authenticated;

revoke all on function public.shop_main_branch(uuid) from public;
revoke all on function public.shop_main_branch(uuid) from anon;
revoke all on function public.shop_main_branch(uuid) from authenticated;

-- ----------------------------------------------------------------------------
-- 12) تحقق
-- ----------------------------------------------------------------------------
do $$
declare
  v_col      integer;
  v_linked   integer;
  v_unlinked integer;
begin
  select count(*) into v_col
  from information_schema.columns
  where table_schema = 'public' and table_name = 'owner_accounts' and column_name = 'user_id';

  select count(*) into v_linked
  from public.owner_accounts a
  where a.user_id is not null;

  select count(*) into v_unlinked
  from public.shops s
  where s.owner_id is not null
    and not exists (select 1 from public.owner_accounts a where a.user_id = s.owner_id);

  raise notice 'owner_accounts.user_id: %', case when v_col = 1 then 'موجود' else 'ناقص' end;
  raise notice 'حسابات مربوطة بحساب Auth: %', v_linked;
  raise notice 'متاجر مالهاش حساب على الموقع: %', v_unlinked;
  raise notice 'owner_password_resets: %', case when to_regclass('public.owner_password_resets') is null then 'ناقص' else 'جاهز' end;
end;
$$;
