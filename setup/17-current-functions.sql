-- ============================================================================
-- EG SOFT — خطوة 17 من 35: النسخة الشغالة من الدوال اللي عرّفتها الملفات الأولى أقدم
--
-- الملف الأصلي في المستودع: egsoft-dashboard-current-functions.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — توقيعات دوال الرفع زي ما هي شغالة
-- ملف تكميلي، بيتنفّذ بعد egsoft-dashboard-sync.sql (وبعد multitenant.sql
-- وschema.sql اللي فيهم النسخة القديمة من نفس الدوال).
-- آمن لو اتنفّذ أكتر من مرة.
--
-- ليه الملف ده موجود:
--   الدوال اللي التطبيق بيرفع بيها (الساعات والحضور وتسجيل الفرع وطلب الرفع)
--   اتضاف لها معامل الجهاز p_machine_id، وتسجيل الفرع بقى بياخد كود التنصيب
--   وحساب المالك. الملفات القديمة لسه بتعرّف النسخة القديمة، والفروق دي معناها
--   إن مشروع جديد يتعمل من المستودع يطلع بدوال التطبيق مابيعرفهاش.
--
--   الملف ده بيحط النسخة الشغالة بالظبط، وبيشيل التوقيع القديم لو موجود.
--   القيم الجديدة كلها ليها قيم افتراضية، فالتطبيق اللي مابيبعتهاش بيفضل شغال.
--
-- اتنقل من المشروع الشغال يوم 2026-12-28. أي تغيير هنا لازم يتنفّذ على المشروع
-- كمان، والعكس.
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- أعمدة الدوال الشغالة بتقراها والملفات القديمة مابتعملهاش
-- ----------------------------------------------------------------------------
alter table public.branches add column if not exists install_code text;
alter table public.branches add column if not exists install_code_created_at timestamptz;
alter table public.branches add column if not exists install_code_used_at timestamptz;
alter table public.shops add column if not exists require_install_code boolean not null default false;
alter table public.hourly_summaries add column if not exists collected_total numeric not null default 0;
alter table public.hourly_summaries add column if not exists delivery_commissions_total numeric not null default 0;



-- ----------------------------------------------------------------------------
-- branch_login
-- ----------------------------------------------------------------------------
-- نفس التوقيع، بس النسخة الشغالة: الملفات الأولى بتعرّف نسخة أقدم من غير حماية المحاولات.

CREATE OR REPLACE FUNCTION public.branch_login(p_code text, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch   public.branches;
  v_shop     public.shops;
  v_token    text;
  v_expires  timestamptz := now() + interval '12 hours';
  v_id       uuid;
  v_generic  text := 'كود الفرع أو كلمة السر غلط';
  v_ip       text := public.request_ip();
begin
  if coalesce(trim(p_code), '') = '' or coalesce(p_password, '') = '' then
    raise exception 'كود الفرع وكلمة السر مطلوبين' using errcode = '22023';
  end if;

  -- حد أقصى للمحاولات من نفس الجهاز، عشان محدش يقفل فرع حد تاني بالتخمين
  if not public.branch_login_allowed(v_ip) then
    return jsonb_build_object(
      'ok', false,
      'error', 'محاولات كتير من نفس الجهاز. استنى دقيقة وجرّب تاني.'
    );
  end if;
  perform public.branch_login_note(v_ip, upper(trim(p_code)));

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
$function$;

revoke all on function public.branch_login(p_code text, p_password text) from public;
grant execute on function public.branch_login(p_code text, p_password text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- claim_sync_request
-- ----------------------------------------------------------------------------
-- التوقيع القديم اللي الملفات الأولى كانت بتعرّفه (لو موجود على قاعدة قديمة).
drop function if exists public.claim_sync_request(uuid, text);

CREATE OR REPLACE FUNCTION public.claim_sync_request(p_branch_id uuid, p_ingest_key text, p_machine_id text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch  public.branches;
  v_request public.sync_requests;
  v_sub     jsonb;
  v_slug    text;
  v_device  jsonb;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  v_slug := public.ensure_menu_slug(v_branch.id);

  -- حالة الاشتراك بترجع مع نفس النداء اللي التطبيق بيعمله كل دقيقة،
  -- عشان التطبيق يعرضها من غير أي نداء زيادة
  select jsonb_build_object(
           'active', (c.expires_on >= (now() at time zone 'utc')::date),
           'expires_on', c.expires_on,
           'period_month', c.period_month,
           'branch_code', c.branch_code
         )
  into v_sub
  from public.subscription_codes c
  where upper(c.branch_code) = upper(coalesce(v_branch.code, ''))
    and c.revoked_at is null
  order by c.expires_on desc
  limit 1;

  v_sub := coalesce(v_sub, jsonb_build_object('active', false, 'expires_on', null, 'period_month', null, 'branch_code', v_branch.code));

  -- حالة الجهاز بترجع مع نفس النداء، عشان التطبيق يعرف يرفع ولا يستنى موافقة
  v_device := public.device_state(v_branch.id, p_machine_id);

  select * into v_request
  from public.sync_requests r
  where r.branch_id = v_branch.id
    and r.completed_at is null
    and (r.claimed_at is null or r.claimed_at < now() - interval '3 minutes')
  order by r.requested_at
  limit 1;

  if not found then
    return jsonb_build_object(
      'requested', false,
      'server_time', now(),
      'last_seen_at', v_branch.last_seen_at,
      'subscription', v_sub,
      'menu_slug', v_slug,
      'menu_url', public.menu_url(v_slug),
      'device', v_device
    );
  end if;

  update public.sync_requests
     set claimed_at = now()
   where id = v_request.id;

  return jsonb_build_object(
    'requested', true,
    'request_id', v_request.id,
    'requested_at', v_request.requested_at,
    'server_time', now(),
    'subscription', v_sub,
    'menu_slug', v_slug,
    'menu_url', public.menu_url(v_slug),
    'device', v_device
  );
end;
$function$;

grant execute on function public.claim_sync_request(p_branch_id uuid, p_ingest_key text, p_machine_id text) to public, anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- dashboard_login_branch
-- ----------------------------------------------------------------------------
-- نفس التوقيع، بس النسخة الشغالة: الملفات الأولى بتعرّف نسخة أقدم من غير حماية المحاولات.

CREATE OR REPLACE FUNCTION public.dashboard_login_branch(p_code text, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch  public.branches;
  v_shop    public.shops;
  v_token   text;
  v_id      uuid;
  v_expires timestamptz := now() + interval '12 hours';
  v_generic text := 'كود الفرع أو كلمة السر غلط';
  v_ip_until timestamptz;
  v_key     text;
begin
  if coalesce(btrim(p_code), '') = '' or coalesce(p_password, '') = '' then
    raise exception 'كود الفرع وكلمة السر مطلوبين' using errcode = '22023';
  end if;

  v_key := upper(btrim(p_code));

  v_ip_until := public.dashboard_ip_blocked_until('branch', v_key);
  if v_ip_until is not null then
    return jsonb_build_object('ok', false, 'error', 'محاولات كتير غلط من الجهاز ده. جرّب تاني بعد شوية.', 'retry_after', v_ip_until);
  end if;

  select * into v_branch from public.branches b where upper(btrim(b.code)) = v_key;

  if not found or v_branch.login_password_hash is null then
    perform public.dashboard_note_failure('branch', v_key);
    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  if v_branch.login_locked_until is not null and v_branch.login_locked_until > now() then
    return jsonb_build_object('ok', false, 'error', 'محاولات كتير غلط على الفرع ده. جرّب تاني بعد شوية.', 'locked_until', v_branch.login_locked_until);
  end if;

  if not public.dashboard_password_ok(p_password, v_branch.login_password_hash) then
    perform public.dashboard_note_failure('branch', v_key);
    update public.branches
       set login_failed_count = case when login_failed_count + 1 >= 100 then 0 else login_failed_count + 1 end,
           login_locked_until = case when login_failed_count + 1 >= 100 then now() + interval '30 minutes' else login_locked_until end
     where id = v_branch.id;
    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  perform public.dashboard_clear_failures('branch', v_key);

  select * into v_shop from public.shops s where s.id = v_branch.shop_id;

  update public.branches
     set login_failed_count = 0,
         login_locked_until = null
   where id = v_branch.id;

  v_token := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');

  insert into public.branch_sessions (branch_id, shop_id, token_hash, expires_at)
  values (v_branch.id, v_branch.shop_id, encode(extensions.digest(v_token, 'sha256'), 'hex'), v_expires)
  returning id into v_id;

  delete from public.branch_sessions
  where branch_id = v_branch.id and expires_at < now() - interval '7 days';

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
$function$;

revoke all on function public.dashboard_login_branch(p_code text, p_password text) from public;
grant execute on function public.dashboard_login_branch(p_code text, p_password text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- dashboard_login_owner
-- ----------------------------------------------------------------------------
-- نفس التوقيع، بس النسخة الشغالة: الملفات الأولى بتعرّف نسخة أقدم من غير حماية المحاولات.

CREATE OR REPLACE FUNCTION public.dashboard_login_owner(p_username text, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_account public.owner_accounts;
  v_token   text;
  v_expires timestamptz := now() + interval '12 hours';
  v_generic text := 'اسم المستخدم أو كلمة السر غلط';
  v_branches integer;
  v_ip_until timestamptz;
  v_key text;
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

  select * into v_account
  from public.owner_accounts a
  where a.username_key = v_key;

  if not found then
    perform public.dashboard_note_failure('owner', v_key);
    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  if v_account.password_hash is null then
    return jsonb_build_object(
      'ok', false,
      'error', 'الحساب ده لسه ما اتظبطتلوش كلمة سر. افتح إعدادات الجهاز الرئيسي في الفرع، وفي «حساب المالك على الموقع» اكتب اسم المستخدم ده وكلمة السر.'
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
$function$;

revoke all on function public.dashboard_login_owner(p_username text, p_password text) from public;
grant execute on function public.dashboard_login_owner(p_username text, p_password text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- ingest_attendance
-- ----------------------------------------------------------------------------
-- التوقيع القديم اللي الملفات الأولى كانت بتعرّفه (لو موجود على قاعدة قديمة).
drop function if exists public.ingest_attendance(uuid, text, date, jsonb, jsonb);

CREATE OR REPLACE FUNCTION public.ingest_attendance(p_branch_id uuid, p_ingest_key text, p_work_date date, p_staff jsonb, p_attendance jsonb, p_machine_id text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch   public.branches;
  v_date     date := coalesce(p_work_date, (now() at time zone 'Africa/Cairo')::date);
  v_row      jsonb;
  v_ext      text;
  v_staff_id uuid;
  v_saved    integer := 0;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  -- 1) تسجيل الموظفين (لو مش موجودين)
  for v_row in select * from jsonb_array_elements(coalesce(p_staff, '[]'::jsonb))
  loop
    v_ext := coalesce(v_row ->> 'external_id', v_row ->> 'id', v_row ->> 'name');
    continue when coalesce(v_ext, '') = '';

    insert into public.staff (shop_id, branch_id, name, role, is_active)
    select v_branch.shop_id, v_branch.id, coalesce(v_row ->> 'name', 'موظف'), v_row ->> 'role', true
    where not exists (
      select 1 from public.staff st
      where st.shop_id = v_branch.shop_id
        and st.branch_id = v_branch.id
        and st.name = coalesce(v_row ->> 'name', 'موظف')
    );
  end loop;

  -- 2) تسجيل الحضور
  for v_row in select * from jsonb_array_elements(coalesce(p_attendance, '[]'::jsonb))
  loop
    select st.id into v_staff_id
    from public.staff st
    where st.shop_id = v_branch.shop_id
      and st.branch_id = v_branch.id
      and st.name = coalesce(v_row ->> 'name', '')
    limit 1;

    continue when v_staff_id is null;

    insert into public.attendance as a (
      shop_id, branch_id, staff_id, work_date,
      check_in_at, check_out_at, status, late_minutes, updated_at
    )
    values (
      v_branch.shop_id, v_branch.id, v_staff_id, v_date,
      nullif(v_row ->> 'check_in_at', '')::timestamptz,
      nullif(v_row ->> 'check_out_at', '')::timestamptz,
      coalesce(nullif(v_row ->> 'status', ''), 'present'),
      coalesce(nullif(v_row ->> 'late_minutes', '')::integer, 0),
      now()
    )
    on conflict (staff_id, work_date) do update set
      check_in_at  = excluded.check_in_at,
      check_out_at = excluded.check_out_at,
      status       = excluded.status,
      late_minutes = excluded.late_minutes,
      updated_at   = now();

    v_saved := v_saved + 1;
  end loop;

  update public.branches set last_seen_at = now() where id = v_branch.id;

  return jsonb_build_object('ok', true, 'work_date', v_date, 'rows', v_saved);
end;
$function$;

grant execute on function public.ingest_attendance(p_branch_id uuid, p_ingest_key text, p_work_date date, p_staff jsonb, p_attendance jsonb, p_machine_id text) to public, anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- ingest_hourly_summary
-- ----------------------------------------------------------------------------
-- التوقيع القديم اللي الملفات الأولى كانت بتعرّفه (لو موجود على قاعدة قديمة).
drop function if exists public.ingest_hourly_summary(uuid, text, timestamptz, jsonb);

CREATE OR REPLACE FUNCTION public.ingest_hourly_summary(p_branch_id uuid, p_ingest_key text, p_bucket_hour timestamp with time zone, p_payload jsonb, p_machine_id text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch          public.branches;
  v_date            date;
  v_payload         jsonb := coalesce(p_payload, '{}'::jsonb);
  v_top_items       jsonb;
  v_expenses        jsonb;
  v_returns         jsonb;
  v_expenses_total  numeric(14, 2);
  v_returns_count   integer;
  v_returns_amount  numeric(14, 2);
  v_discounts_total numeric(14, 2);
  v_id              uuid;
  v_currency        text;
begin
  if p_branch_id is null or coalesce(p_ingest_key, '') = '' then
    raise exception 'branch_id و ingest_key مطلوبين';
  end if;

  select * into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  -- لو التطبيق بعت عملة، لازم تكون نفس عملة الفرع
  v_currency := upper(coalesce(v_payload ->> 'currency', ''));
  if v_currency <> '' and v_currency <> v_branch.currency then
    raise exception 'العملة المرسلة (%) مش عملة الفرع (%)', v_currency, v_branch.currency
      using errcode = '22000';
  end if;

  v_top_items := case when jsonb_typeof(v_payload -> 'top_items') = 'array'
                      then v_payload -> 'top_items' else '[]'::jsonb end;
  v_expenses  := case when jsonb_typeof(v_payload -> 'expenses') = 'array'
                      then v_payload -> 'expenses' else '[]'::jsonb end;
  v_returns   := case when jsonb_typeof(v_payload -> 'returns') = 'array'
                      then v_payload -> 'returns' else '[]'::jsonb end;

  v_expenses_total := coalesce(
    nullif(v_payload ->> 'expenses_total', '')::numeric,
    (select coalesce(sum((e ->> 'amount')::numeric), 0) from jsonb_array_elements(v_expenses) e),
    0
  );

  v_returns_count := coalesce(
    nullif(v_payload ->> 'returns_count', '')::integer,
    jsonb_array_length(v_returns)
  );

  v_returns_amount := coalesce(
    nullif(v_payload ->> 'returns_amount', '')::numeric,
    (select coalesce(sum((r ->> 'amount')::numeric), 0) from jsonb_array_elements(v_returns) r),
    0
  );

  -- إجمالي الخصومات: null يعني الفرع ما بعتش الرقم، وده مش صفر
  v_discounts_total := nullif(v_payload ->> 'discounts_total', '')::numeric;

  v_date := coalesce(
    nullif(v_payload ->> 'business_date', '')::date,
    (coalesce(p_bucket_hour, now()) at time zone v_branch.timezone)::date
  );

  insert into public.hourly_summaries as s (
    shop_id, branch_id, bucket_hour, business_date,
    sales_total, orders_count,
    cash_total, card_total, wallet_total,
    cancelled_orders, cancelled_amount, open_tables, running_delivery,
    top_items, expenses, expenses_total, discounts_total,
    returns_count, returns_amount, returns_items,
    collected_total, delivery_commissions_total,
    payload, updated_at
  )
  values (
    v_branch.shop_id, v_branch.id, p_bucket_hour, v_date,
    coalesce(nullif(v_payload ->> 'sales_total', '')::numeric, 0),
    coalesce(nullif(v_payload ->> 'orders_count', '')::integer, 0),
    coalesce(nullif(v_payload #>> '{payments,cash}', '')::numeric, 0),
    coalesce(nullif(v_payload #>> '{payments,card}', '')::numeric, 0),
    coalesce(nullif(v_payload #>> '{payments,wallet}', '')::numeric, 0),
    coalesce(nullif(v_payload ->> 'cancelled_orders', '')::integer, 0),
    coalesce(nullif(v_payload ->> 'cancelled_amount', '')::numeric, 0),
    coalesce(nullif(v_payload ->> 'open_tables', '')::integer, 0),
    coalesce(nullif(v_payload ->> 'running_delivery', '')::integer, 0),
    v_top_items, v_expenses, v_expenses_total, v_discounts_total,
    v_returns_count, v_returns_amount, v_returns,
    coalesce(nullif(v_payload ->> 'collected_total', '')::numeric, 0),
    coalesce(nullif(v_payload ->> 'delivery_commissions_total', '')::numeric, 0),
    -- بدل ما نخزّن نسخة كاملة من الرفع (كانت نص حجم الصف)، بنحفظ حاجة صغيرة للفحص بس
    jsonb_build_object('currency', v_currency, 'business_date', v_date, 'payload_version', 2),
    now()
  )
  on conflict (branch_id, bucket_hour) do update set
    shop_id          = excluded.shop_id,
    business_date    = excluded.business_date,
    sales_total      = excluded.sales_total,
    orders_count     = excluded.orders_count,
    cash_total       = excluded.cash_total,
    card_total       = excluded.card_total,
    wallet_total     = excluded.wallet_total,
    cancelled_orders = excluded.cancelled_orders,
    cancelled_amount = excluded.cancelled_amount,
    open_tables      = excluded.open_tables,
    running_delivery = excluded.running_delivery,
    top_items        = excluded.top_items,
    expenses         = excluded.expenses,
    expenses_total   = excluded.expenses_total,
    discounts_total  = coalesce(excluded.discounts_total, s.discounts_total),
    returns_count    = excluded.returns_count,
    returns_amount   = excluded.returns_amount,
    returns_items    = excluded.returns_items,
    collected_total  = excluded.collected_total,
    delivery_commissions_total = excluded.delivery_commissions_total,
    payload          = excluded.payload,
    updated_at       = now()
  returning s.id into v_id;

  update public.branches
     set last_seen_at = now(),
         owner_username = coalesce(lower(nullif(trim(v_payload->>'owner_username'), '')), owner_username),
         owner_new_account = coalesce((v_payload->>'owner_new_account')::boolean, owner_new_account)
   where id = v_branch.id;

  -- الرفع ده بيقفل أي طلب مزامنة مفتوح للفرع
  update public.sync_requests
     set completed_at = now()
   where branch_id = v_branch.id
     and completed_at is null;

  return jsonb_build_object(
    'ok', true,
    'summary_id', v_id,
    'branch_id', v_branch.id,
    'business_date', v_date,
    'bucket_hour', p_bucket_hour
  );
end;
$function$;

revoke all on function public.ingest_hourly_summary(p_branch_id uuid, p_ingest_key text, p_bucket_hour timestamp with time zone, p_payload jsonb, p_machine_id text) from public;
grant execute on function public.ingest_hourly_summary(p_branch_id uuid, p_ingest_key text, p_bucket_hour timestamp with time zone, p_payload jsonb, p_machine_id text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- register_branch
-- ----------------------------------------------------------------------------
-- التوقيع القديم اللي الملفات الأولى كانت بتعرّفه (لو موجود على قاعدة قديمة).
drop function if exists public.register_branch(text, text, text, text, text);

CREATE OR REPLACE FUNCTION public.register_branch(p_shop_code text, p_branch_name text, p_branch_code text DEFAULT NULL::text, p_currency text DEFAULT 'EGP'::text, p_timezone text DEFAULT 'Africa/Cairo'::text, p_install_code text DEFAULT NULL::text, p_owner_username text DEFAULT NULL::text, p_owner_new_account boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_shop    public.shops;
  v_branch  public.branches;
  v_cur     text := upper(coalesce(nullif(trim(p_currency), ''), 'EGP'));
  v_code    text := upper(nullif(trim(coalesce(p_branch_code, '')), ''));
  v_name    text := trim(coalesce(p_branch_name, ''));
  v_install text := upper(nullif(trim(coalesce(p_install_code, '')), ''));
  v_owner   text := lower(nullif(trim(coalesce(p_owner_username, '')), ''));
  v_matched text;
  v_slug    text;
begin
  if coalesce(trim(p_shop_code), '') = '' then
    raise exception 'كود المتجر مطلوب';
  end if;
  if v_name = '' and v_code is null then
    raise exception 'اسم الفرع أو كود الفرع مطلوب';
  end if;
  if v_cur not in ('EGP', 'SAR') then
    raise exception 'العملة لازم تكون EGP أو SAR';
  end if;

  select * into v_shop from public.shops s where upper(s.code) = upper(trim(p_shop_code));
  if not found then
    raise exception 'كود المتجر غلط' using errcode = '22023';
  end if;

  -- 1) الفرع بكوده جوّه نفس المتجر
  if v_code is not null then
    select * into v_branch
    from public.branches b
    where b.shop_id = v_shop.id and upper(coalesce(b.code, '')) = v_code
    limit 1;

    if found then
      v_matched := 'code';
    else
      select * into v_branch
      from public.branches b
      where upper(coalesce(b.code, '')) = v_code and b.shop_id <> v_shop.id
      limit 1;

      if found then
        return jsonb_build_object(
          'ok', false,
          'error', 'كود الفرع ده مستخدم في متجر تاني. غيّر كود الفرع من إعدادات التطبيق لرقم أو حروف تانية.',
          'code', v_code
        );
      end if;
    end if;
  end if;

  -- 2) الاسم كحل تاني
  if v_matched is null and v_name <> '' then
    select * into v_branch
    from public.branches b
    where b.shop_id = v_shop.id and b.name = v_name
    limit 1;

    if found then
      v_matched := 'name';
    end if;
  end if;

  if v_matched is not null then
    -- المتجر بيطلب كود تنصيب؟
    if v_shop.require_install_code then
      if v_branch.install_code is null then
        return jsonb_build_object(
          'ok', false,
          'error', 'الفرع ده محتاج كود تنصيب. صاحب النظام يعمل كود جديد من لوحة المالك ويبعتهولك.'
        );
      end if;

      if v_branch.install_code_used_at is not null then
        return jsonb_build_object(
          'ok', false,
          'error', 'كود التنصيب بتاع الفرع ده اتستخدم قبل كده. لو بتنصب من جديد، اطلب كود تنصيب جديد من صاحب النظام.'
        );
      end if;

      if v_install is null then
        return jsonb_build_object(
          'ok', false,
          'error', 'اكتب كود التنصيب اللي صاحب النظام بعتهولك.'
        );
      end if;

      if upper(v_branch.install_code) <> v_install then
        return jsonb_build_object(
          'ok', false,
          'error', 'كود التنصيب غلط. راجع الكود مع صاحب النظام.'
        );
      end if;

      update public.branches
         set install_code_used_at = now(),
             owner_username = coalesce(v_owner, owner_username),
             owner_new_account = coalesce(p_owner_new_account, owner_new_account)
       where id = v_branch.id
       returning * into v_branch;
    end if;

    if v_owner is not null then
      update public.branches
         set owner_username = v_owner,
             owner_new_account = coalesce(p_owner_new_account, owner_new_account)
       where id = v_branch.id
       returning * into v_branch;
    end if;

    v_slug := public.ensure_menu_slug(v_branch.id);

    return jsonb_build_object(
      'ok', true,
      'shop_id', v_shop.id,
      'shop_code', v_shop.code,
      'branch_id', v_branch.id,
      'branch_name', v_branch.name,
      'branch_code', v_branch.code,
      'menu_slug', v_slug,
      'menu_url', public.menu_url(v_slug),
      'code_sent', v_code,
      'matched_by', v_matched,
      'install_code_required', v_shop.require_install_code,
      'install_code_used', v_shop.require_install_code,
      'currency', v_branch.currency,
      'ingest_key', v_branch.ingest_key,
      'existing', true
    );
  end if;

  -- 3) مفيش فرع مطابق: الإنشاء مسموح بس لو المتجر مش بيطلب كود تنصيب
  if v_shop.require_install_code then
    return jsonb_build_object(
      'ok', false,
      'error', 'الفرع ده مش متسجل. صاحب النظام لازم يعمله من لوحة المالك ويبعتلك كود التنصيب.'
    );
  end if;

  insert into public.branches (shop_id, name, code, currency, timezone, owner_username, owner_new_account)
  values (
    v_shop.id,
    coalesce(nullif(v_name, ''), 'فرع ' || v_code),
    v_code,
    v_cur,
    coalesce(nullif(trim(p_timezone), ''), 'Africa/Cairo'),
    v_owner,
    coalesce(p_owner_new_account, false)
  )
  returning * into v_branch;

  v_slug := public.ensure_menu_slug(v_branch.id);

  return jsonb_build_object(
    'ok', true,
    'shop_id', v_shop.id,
    'shop_code', v_shop.code,
    'branch_id', v_branch.id,
    'branch_name', v_branch.name,
    'branch_code', v_branch.code,
    'menu_slug', v_slug,
    'menu_url', public.menu_url(v_slug),
    'code_sent', v_code,
    'matched_by', 'created',
    'install_code_required', false,
    'install_code_used', false,
    'currency', v_branch.currency,
    'ingest_key', v_branch.ingest_key,
    'existing', false
  );
end;
$function$;

revoke all on function public.register_branch(p_shop_code text, p_branch_name text, p_branch_code text, p_currency text, p_timezone text, p_install_code text, p_owner_username text, p_owner_new_account boolean) from public;
grant execute on function public.register_branch(p_shop_code text, p_branch_name text, p_branch_code text, p_currency text, p_timezone text, p_install_code text, p_owner_username text, p_owner_new_account boolean) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- request_branch_sync
-- ----------------------------------------------------------------------------
-- نفس التوقيع، بس النسخة الشغالة: الملفات الأولى بتعرّف نسخة أقدم من غير حماية المحاولات.

CREATE OR REPLACE FUNCTION public.request_branch_sync(p_branch_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid      uuid := auth.uid();
  v_branch   public.branches;
  v_existing public.sync_requests;
  v_new      public.sync_requests;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;

  -- الفرع بتاع المالك لو هو مربوط بحسابه، أو تابع لمتجر مملوك ليه
  select b.* into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.id in (select public.current_owner_branch_ids());

  if not found then
    raise exception 'الفرع ده مش بتاعك' using errcode = '42501';
  end if;

  -- طلب مفتوح من آخر دقيقتين؟ رجّعه بدل ما نكدّس طلبات
  select * into v_existing
  from public.sync_requests r
  where r.branch_id = v_branch.id
    and r.completed_at is null
    and r.requested_at > now() - interval '2 minutes'
  order by r.requested_at desc
  limit 1;

  if found then
    return jsonb_build_object(
      'ok', true,
      'request_id', v_existing.id,
      'requested_at', v_existing.requested_at,
      'reused', true
    );
  end if;

  insert into public.sync_requests (shop_id, branch_id, requested_by)
  values (v_branch.shop_id, v_branch.id, v_uid)
  returning * into v_new;

  -- تنظيف الطلبات القديمة لنفس الفرع
  delete from public.sync_requests
  where branch_id = v_branch.id
    and requested_at < now() - interval '7 days';

  return jsonb_build_object(
    'ok', true,
    'request_id', v_new.id,
    'requested_at', v_new.requested_at,
    'reused', false
  );
end;
$function$;

revoke all on function public.request_branch_sync(p_branch_id uuid) from public;
grant execute on function public.request_branch_sync(p_branch_id uuid) to authenticated, service_role;

commit;
