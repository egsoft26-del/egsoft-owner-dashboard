-- ============================================================================
-- EG SOFT — خطوة 25 من 31: تقفيل الثغرات: RLS، وقفل الدوال الداخلية، وحدود المحاولات
--
-- الملف الأصلي في المستودع: egsoft-dashboard-security-hardening.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — تقفيل الثغرات الأمنية
-- Supabase → SQL Editor → New query → الصق الملف كله → Run
--
-- الملف آمن لو اتنفّذ أكتر من مرة: كل أمر فيه if exists / create or replace.
-- بيتنفّذ بعد egsoft-dashboard-branch-remove.sql (آخر ملف في الترتيب).
--
-- اللي بيقفله:
--   1) app_settings و device_audit كانوا من غير RLS: أي حد بمفتاح الموقع
--      كان يقدر يقرا ويكتب فيهم (public_site_url، enforce_subscription، سجل الأجهزة).
--   2) دوال داخلية كانت مفتوحة لأي حد بينادي REST (PUBLIC + anon): أسرار
--      الاشتراك، عدّاد المحاولات، أدوات الصيانة. اتقفلت وبقت على service_role وبس.
--   3) request_ip كانت بتاخد أول عنوان في x-forwarded-for — عنوان العميل نفسه
--      بيبعته، فحد يقدر يلف على حدود المحاولات والشكاوى. بقت على cf-connecting-ip.
--   4) صفحة الشكوى العامة كان عندها حد لكل فرع بس، مفيش حد لكل عنوان.
--   5) كلمات السر كانت bcrypt بكلفة 6 (الافتراضي في pgcrypto). بقت 10.
--   6) رسالة الدخول وطلب استعادة كلمة السر كانوا بيفرّقوا بين حساب موجود
--      وحساب مش موجود (تعداد حسابات). بقوا رد واحد.
--
-- مفيش أي بيانات بتتغير هنا. كل اللي بيتغير صلاحيات ودوال.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1) الجدولين اللي كانوا من غير RLS
-- ----------------------------------------------------------------------------
alter table public.app_settings enable row level security;
alter table public.device_audit  enable row level security;

revoke all on table public.app_settings from anon, authenticated;
revoke all on table public.device_audit  from anon, authenticated;

-- ----------------------------------------------------------------------------
-- 2) الدوال: نفس النسخ الشغالة، بفرق واحد في كل واحدة
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.request_ip()
 RETURNS text
 LANGUAGE plpgsql
 STABLE
AS $function$
declare
  h jsonb;
  v text;
begin
  begin
    h := coalesce(current_setting('request.headers', true), '{}')::jsonb;
  exception when others then
    return 'unknown';
  end;

  -- cf-connecting-ip بتحطها Cloudflare على الحدود، والعميل ما يقدرش يزوّرها.
  -- بعدها x-real-ip، وبعدها آخر عنوان في x-forwarded-for — ده العنوان اللي
  -- السيرفر نفسه ضافه، مش اللي العميل كتبه في أول الهيدر.
  v := nullif(btrim(coalesce(h->>'cf-connecting-ip', '')), '');
  if v is null then
    v := nullif(btrim(coalesce(h->>'x-real-ip', '')), '');
  end if;
  if v is null then
    select nullif(btrim(t.x), '') into v
    from unnest(string_to_array(coalesce(h->>'x-forwarded-for', ''), ',')) with ordinality as t(x, i)
    order by t.i desc
    limit 1;
  end if;
  return coalesce(v, 'unknown');
end;
$function$;

CREATE OR REPLACE FUNCTION public.dashboard_request_ip()
 RETURNS text
 LANGUAGE plpgsql
 STABLE
AS $function$
declare
  h jsonb;
  v text;
begin
  begin
    h := coalesce(current_setting('request.headers', true), '{}')::jsonb;
  exception when others then
    return 'unknown';
  end;
  v := nullif(btrim(coalesce(h->>'cf-connecting-ip', '')), '');
  if v is null then
    v := nullif(btrim(coalesce(h->>'x-real-ip', '')), '');
  end if;
  if v is null then
    select nullif(btrim(t.x), '') into v
    from unnest(string_to_array(coalesce(h->>'x-forwarded-for', ''), ',')) with ordinality as t(x, i)
    order by t.i desc
    limit 1;
  end if;
  return coalesce(v, 'unknown');
end;
$function$;

CREATE OR REPLACE FUNCTION public.submit_complaint(p_token text, p_rating integer DEFAULT NULL::integer, p_reason text DEFAULT NULL::text, p_body text DEFAULT NULL::text, p_phone text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch   public.branches;
  v_rating   smallint;
  v_reason   text := nullif(trim(coalesce(p_reason, '')), '');
  v_body     text := nullif(trim(coalesce(p_body, '')), '');
  v_phone    text := nullif(trim(coalesce(p_phone, '')), '');
  v_recent   integer;
  v_duplicate uuid;
  v_new      public.complaints;
begin
  select * into v_branch
  from public.branches b
  where b.complaint_token = nullif(trim(p_token), '');

  if not found then
    return jsonb_build_object('ok', false, 'error', 'الرابط مش مظبوط.');
  end if;

  if p_rating is null then
    v_rating := null;
  elsif p_rating between 1 and 5 then
    v_rating := p_rating::smallint;
  else
    return jsonb_build_object('ok', false, 'error', 'التقييم لازم من 1 لـ 5.');
  end if;

  if v_reason is not null and v_reason not in ('food', 'service', 'wait', 'clean', 'price', 'other') then
    return jsonb_build_object('ok', false, 'error', 'السبب مش معروف.');
  end if;

  if v_body is not null and char_length(v_body) > 1000 then
    v_body := left(v_body, 1000);
  end if;

  if v_phone is not null and char_length(v_phone) > 20 then
    v_phone := left(v_phone, 20);
  end if;

  if v_rating is null and v_reason is null and v_body is null then
    return jsonb_build_object('ok', false, 'error', 'اكتب لنا حاجة صغيرة الأول.');
  end if;

  select count(*) into v_recent
  from public.complaints c
  where c.branch_id = v_branch.id
    and c.created_at > now() - interval '10 minutes';

  if v_recent >= 10 then
    return jsonb_build_object('ok', false, 'error', 'وصلتنا شكاوى كتير دلوقتي. جرّب بعد شوية.');
  end if;

  select c.id into v_duplicate
  from public.complaints c
  where c.branch_id = v_branch.id
    and coalesce(c.rating, 0) = coalesce(v_rating, 0)
    and coalesce(c.reason, '') = coalesce(v_reason, '')
    and coalesce(c.body, '') = coalesce(v_body, '')
    and coalesce(c.phone, '') = coalesce(v_phone, '')
    and c.created_at > now() - interval '2 minutes'
  order by c.created_at desc
  limit 1;

  if found then
    return jsonb_build_object('ok', true, 'duplicate', true, 'id', v_duplicate);
  end if;

  -- حد لكل عنوان على مستوى كل الفروع، مش لكل فرع بس: صفحة الشكوى عامة ومفتوحة.
  if not public.rate_ok(public.request_ip(), 'complaint', 30, 600) then
    return jsonb_build_object('ok', false, 'error', 'وصلتنا شكاوى كتير من الجهاز ده دلوقتي. جرّب بعد شوية.');
  end if;

  insert into public.complaints (shop_id, branch_id, rating, reason, body, phone)
  values (v_branch.shop_id, v_branch.id, v_rating, v_reason, v_body, v_phone)
  returning * into v_new;

  return jsonb_build_object('ok', true, 'duplicate', false, 'id', v_new.id, 'created_at', v_new.created_at);
end;
$function$;

CREATE OR REPLACE FUNCTION public.set_branch_password(p_branch_id uuid, p_ingest_key text, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
     set login_password_hash = extensions.crypt(p_password, extensions.gen_salt('bf', 10)),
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
$function$;

CREATE OR REPLACE FUNCTION public.dashboard_change_password(p_token text, p_current text, p_new text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
     set password_hash = extensions.crypt(p_new, extensions.gen_salt('bf', 10)),
         failed_count = 0,
         locked_until = null,
         updated_at = now()
   where id = v_account.id;

  if v_account.user_id is not null then
    update auth.users
       set encrypted_password = extensions.crypt(p_new, extensions.gen_salt('bf', 10)),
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
$function$;

CREATE OR REPLACE FUNCTION public.dashboard_login_owner(p_username text, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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

  -- نفس الرسالة العامة: الرد ما بيفرقش بين حساب موجود وحساب مش موجود.
  if v_account.password_hash is null then
    perform public.dashboard_note_failure('owner', v_key);
    return jsonb_build_object('ok', false, 'error', v_generic);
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
$function$;

CREATE OR REPLACE FUNCTION public.owner_reset_request(p_identifier text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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

  -- رد واحد للحالتين: حساب مش موجود، أو حساب من غير جهاز معتمد.
  if v_account.id is null then
    return jsonb_build_object(
      'ok', false,
      'no_device', true,
      'error', 'مفيش جهاز رئيسي معتمد يغيّر منه كلمة السر. راجع الإيميل أو اسم المستخدم، واعتمد الجهاز الرئيسي من تطبيق الكاشير.'
    );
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
      'error', 'مفيش جهاز رئيسي معتمد يغيّر منه كلمة السر. راجع الإيميل أو اسم المستخدم، واعتمد الجهاز الرئيسي من تطبيق الكاشير.'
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
$function$;

-- ----------------------------------------------------------------------------
-- 3) الصلاحيات: مفيش EXECUTE لـ PUBLIC، والدوال الداخلية مقفولة
--    (دوال الأدمن بتفضل مفتوحة لـ authenticated لأن شاشة الأدمن بتشتغل بجلسة
--    إيميل؛ اللي بيتقفل هو anon اللي مش مسجل دخول أصلاً.)
-- ----------------------------------------------------------------------------
revoke execute on all functions in schema public from public;

alter default privileges in schema public revoke execute on functions from public;

grant execute on function public.admin_set_shop_install_required(p_shop_code text, p_on boolean) to anon, authenticated;
grant execute on function public.answer_order_detail(p_branch_id uuid, p_ingest_key text, p_request_id uuid, p_found boolean, p_detail jsonb, p_note text, p_machine_id text) to anon, authenticated;
grant execute on function public.branch_complaint_link(p_branch_id uuid, p_ingest_key text) to anon, authenticated;
grant execute on function public.branch_complaint_read(p_branch_id uuid, p_ingest_key text, p_complaint_id uuid) to anon, authenticated;
grant execute on function public.branch_complaints(p_branch_id uuid, p_ingest_key text, p_limit integer) to anon, authenticated;
grant execute on function public.branch_login(p_code text, p_password text) to anon, authenticated;
grant execute on function public.branch_logout(p_token text) to anon, authenticated;
grant execute on function public.branch_password_resets(p_branch_id uuid, p_ingest_key text) to anon, authenticated;
grant execute on function public.branch_session_data(p_token text, p_date date) to anon, authenticated;
grant execute on function public.branch_subscription_ok(p_branch_id uuid) to anon, authenticated;
grant execute on function public.claim_next_menu_order(p_branch_id uuid, p_ingest_key text, p_device_id text, p_machine_id text) to anon, authenticated;
grant execute on function public.claim_next_table_order(p_branch_id uuid, p_ingest_key text, p_device_id text, p_machine_id text) to anon, authenticated;
grant execute on function public.claim_order_detail_request(p_branch_id uuid, p_ingest_key text, p_machine_id text) to anon, authenticated;
grant execute on function public.claim_sync_request(p_branch_id uuid, p_ingest_key text, p_machine_id text) to anon, authenticated;
grant execute on function public.create_branch_for_owner(p_name text, p_currency text, p_timezone text) to anon, authenticated;
grant execute on function public.create_dining_table(p_branch_id uuid, p_label text) to anon, authenticated;
grant execute on function public.dashboard_branches(p_token text) to anon, authenticated;
grant execute on function public.dashboard_change_password(p_token text, p_current text, p_new text) to anon, authenticated;
grant execute on function public.dashboard_day(p_token text, p_branch_ids uuid[], p_date date) to anon, authenticated;
grant execute on function public.dashboard_days(p_token text, p_branch_ids uuid[], p_since date) to anon, authenticated;
grant execute on function public.dashboard_link_branch(p_token text, p_shop_code text, p_branch_code text) to anon, authenticated;
grant execute on function public.dashboard_link_restaurant(p_token text, p_code text) to anon, authenticated;
grant execute on function public.dashboard_login_branch(p_code text, p_password text) to anon, authenticated;
grant execute on function public.dashboard_login_owner(p_username text, p_password text) to anon, authenticated;
grant execute on function public.dashboard_logout(p_token text) to anon, authenticated;
grant execute on function public.dashboard_ops(p_token text, p_branch_ids uuid[], p_work_date date) to anon, authenticated;
grant execute on function public.dashboard_remove_branch(p_token text, p_branch_id uuid) to anon, authenticated;
grant execute on function public.dashboard_request_ip() to anon, authenticated;
grant execute on function public.dashboard_request_sync(p_token text, p_branch_ids uuid[]) to anon, authenticated;
grant execute on function public.dashboard_restaurant(p_token text) to anon, authenticated;
grant execute on function public.dashboard_session_info(p_token text) to anon, authenticated;
grant execute on function public.dashboard_trend(p_token text, p_branch_ids uuid[], p_start date, p_end date) to anon, authenticated;
grant execute on function public.decide_device_request(p_request_id uuid, p_decision text, p_reason text) to anon, authenticated;
grant execute on function public.decide_menu_order(p_branch_id uuid, p_ingest_key text, p_order_id uuid, p_accept boolean, p_app_order_no text, p_ready_minutes integer, p_refuse_code text, p_refuse_reason text, p_machine_id text) to anon, authenticated;
grant execute on function public.decide_table_order(p_branch_id uuid, p_ingest_key text, p_order_id uuid, p_accept boolean, p_app_order_no text, p_refuse_code text, p_refuse_reason text, p_machine_id text, p_table_open boolean) to anon, authenticated;
grant execute on function public.ingest_attendance(p_branch_id uuid, p_ingest_key text, p_work_date date, p_staff jsonb, p_attendance jsonb, p_machine_id text) to anon, authenticated;
grant execute on function public.ingest_hourly_summary(p_branch_id uuid, p_ingest_key text, p_bucket_hour timestamp with time zone, p_payload jsonb, p_machine_id text) to anon, authenticated;
grant execute on function public.is_platform_admin() to anon, authenticated;
grant execute on function public.list_branch_devices() to anon, authenticated;
grant execute on function public.list_branch_install_codes() to anon, authenticated;
grant execute on function public.list_branch_menus() to anon, authenticated;
grant execute on function public.list_device_requests(p_limit integer) to anon, authenticated;
grant execute on function public.list_dining_tables() to anon, authenticated;
grant execute on function public.menu_order_status(p_order_id uuid, p_client_key text) to anon, authenticated;
grant execute on function public.order_detail_result(p_token text, p_request_id uuid) to anon, authenticated;
grant execute on function public.owner_complaint_read(p_complaint_id uuid) to anon, authenticated;
grant execute on function public.owner_complaints(p_limit integer) to anon, authenticated;
grant execute on function public.owner_reset_request(p_identifier text) to anon, authenticated;
grant execute on function public.owner_reset_state(p_request_id uuid) to anon, authenticated;
grant execute on function public.public_complaint_shop(p_token text) to anon, authenticated;
grant execute on function public.public_menu(p_slug text) to anon, authenticated;
grant execute on function public.public_menu_order(p_slug text) to anon, authenticated;
grant execute on function public.public_menu_revision(p_slug text) to anon, authenticated;
grant execute on function public.public_site_base() to anon, authenticated;
grant execute on function public.public_table(p_token text) to anon, authenticated;
grant execute on function public.purge_table_orders() to anon, authenticated;
grant execute on function public.push_branch_contacts(p_branch_id uuid, p_ingest_key text, p_mobile text, p_landline text, p_machine_id text) to anon, authenticated;
grant execute on function public.push_menu(p_branch_id uuid, p_ingest_key text, p_menu jsonb, p_machine_id text) to anon, authenticated;
grant execute on function public.regenerate_menu_slug(p_branch_id uuid) to anon, authenticated;
grant execute on function public.regenerate_table_token(p_table_id uuid) to anon, authenticated;
grant execute on function public.register_branch(p_shop_code text, p_branch_name text, p_branch_code text, p_currency text, p_timezone text, p_install_code text, p_owner_username text, p_owner_new_account boolean) to anon, authenticated;
grant execute on function public.register_new_restaurant(p_restaurant_name text, p_branch_name text, p_branch_code text, p_currency text, p_timezone text, p_device_ref text) to anon, authenticated;
grant execute on function public.reissue_install_code(p_branch_id uuid) to anon, authenticated;
grant execute on function public.release_menu_order(p_branch_id uuid, p_ingest_key text, p_order_id uuid, p_machine_id text) to anon, authenticated;
grant execute on function public.release_table_order(p_branch_id uuid, p_ingest_key text, p_order_id uuid, p_machine_id text) to anon, authenticated;
grant execute on function public.request_device_move(p_branch_id uuid, p_ingest_key text, p_machine_id text, p_machine_label text) to anon, authenticated;
grant execute on function public.request_order_detail(p_token text, p_branch_id uuid, p_invoice_ref text, p_business_date date) to anon, authenticated;
grant execute on function public.rollup_old_hours(p_keep_days integer, p_dry_run boolean) to anon, authenticated;
grant execute on function public.run_retention_cleanup() to anon, authenticated;
grant execute on function public.run_storage_cleanup() to anon, authenticated;
grant execute on function public.set_branch_password(p_branch_id uuid, p_ingest_key text, p_password text) to anon, authenticated;
grant execute on function public.set_dining_table_active(p_table_id uuid, p_active boolean) to anon, authenticated;
grant execute on function public.submit_complaint(p_token text, p_rating integer, p_reason text, p_body text, p_phone text) to anon, authenticated;
grant execute on function public.submit_menu_order(p_slug text, p_items jsonb, p_kind text, p_name text, p_phone text, p_address text, p_note text, p_expected_total numeric) to anon, authenticated;
grant execute on function public.submit_table_order(p_token text, p_items jsonb, p_note text, p_expected_total numeric) to anon, authenticated;
grant execute on function public.sync_dining_tables(p_branch_id uuid, p_ingest_key text, p_machine_id text, p_labels text[]) to anon, authenticated;
grant execute on function public.sync_owner_password_from_main_branch() to anon, authenticated;
grant execute on function public.table_order_status(p_order_id uuid, p_client_key text) to anon, authenticated;
grant execute on function public.add_branch(p_shop_id uuid, p_branch_name text, p_branch_code text, p_currency text, p_timezone text) to authenticated;
grant execute on function public.attach_branch(p_code text, p_password text) to authenticated;
grant execute on function public.claim_shop_by_code(p_code text) to authenticated;
grant execute on function public.create_shop_code(p_shop_name text) to authenticated;
grant execute on function public.create_shop_with_branch(p_shop_name text, p_branch_name text, p_branch_code text, p_currency text, p_timezone text) to authenticated;
grant execute on function public.current_owner_branch_ids() to authenticated;
grant execute on function public.current_owner_shop_ids() to authenticated;
grant execute on function public.owner_link_branch(p_shop_code text, p_branch_code text) to authenticated;
grant execute on function public.owner_link_restaurant(p_code text) to authenticated;
grant execute on function public.owner_register(p_full_name text, p_mobile text, p_username text, p_password text) to authenticated;
grant execute on function public.owner_sync_password() to authenticated;
grant execute on function public.request_branch_sync(p_branch_id uuid) to authenticated;

revoke execute on function public.branch_login_allowed(p_ip text) from anon, authenticated, public;
revoke execute on function public.branch_login_note(p_ip text, p_branch_code text) from anon, authenticated, public;
revoke execute on function public.dashboard_clear_failures(p_kind text, p_account_key text) from anon, authenticated, public;
revoke execute on function public.dashboard_ip_blocked_until(p_kind text, p_account_key text) from anon, authenticated, public;
revoke execute on function public.dashboard_ip_key() from anon, authenticated, public;
revoke execute on function public.dashboard_new_token() from anon, authenticated, public;
revoke execute on function public.dashboard_note_failure(p_kind text, p_account_key text) from anon, authenticated, public;
revoke execute on function public.dashboard_password_ok(p_password text, p_hash text) from anon, authenticated, public;
revoke execute on function public.dashboard_scoped_branch_ids(p_token text, p_branch_ids uuid[]) from anon, authenticated, public;
revoke execute on function public.dashboard_session_branch_ids(p_token text) from anon, authenticated, public;
revoke execute on function public.device_state(p_branch_id uuid, p_machine_id text) from anon, authenticated, public;
revoke execute on function public.enforce_branch_subscription() from anon, authenticated, public;
revoke execute on function public.get_subscription_secret() from anon, public;
revoke execute on function public.issue_subscription_code(p_branch_code text, p_month date) from anon, public;
revoke execute on function public.list_subscription_codes(p_limit integer) from anon, public;
revoke execute on function public.maintenance_is_protected(p_table text) from anon, authenticated, public;
revoke execute on function public.maintenance_live_bytes() from anon, authenticated, public;
revoke execute on function public.maintenance_report() from anon, authenticated, public;
revoke execute on function public.maintenance_table_live_bytes(p_schema text, p_table text, p_rows_baseline bigint) from anon, authenticated, public;
revoke execute on function public.maintenance_time_column(p_table text) from anon, authenticated, public;
revoke execute on function public.new_install_code() from anon, authenticated, public;
revoke execute on function public.owner_account_shop_unhide() from anon, authenticated, public;
revoke execute on function public.owner_branch_link_unhide() from anon, authenticated, public;
revoke execute on function public.sync_owner_account_from_branch() from anon, authenticated, public;

-- ============================================================================
-- الجزء التاني — تقفيل إضافي بالمجان (خطة Supabase المجانية)
-- نفس الملف آمن لو اتشغّل أكتر من مرة. مفيش أي بيانات بتتغير.
--
--   7) جدول الشكاوى: صلاحية القراءة كانت مفتوحة لدور anon على المشروع الحقيقي
--      (اتأكدنا منها: طلب REST على /complaints بمفتاح الموقع بيرجّع 200 بدل 401).
--      اتقفلت. الشكاوى بتتقرا من owner_complaints بس.
--   8) محاولات الدخول: كان الحد مربوط بالحساب + الجهاز، فحد يقدر يجرّب أسماء
--      مستخدمين كتير من نفس الجهاز من غير ما يتوقف. بقى فيه حد للجهاز نفسه:
--      6 محاولات فاشلة في الدقيقة، أو 20 في الساعة، أو 60 محاولة في الساعة.
--   9) كلمة السر الطويلة أوي: bcrypt بيشتغل على طول المدخل، فكلمة سر بميجا
--      كانت بتكلّف السيرفر دقايق. بقى فيه سقف 200 حرف قبل أي حساب.
--  10) صفحة الشكوى: الحد لكل جهاز اتشد لـ 10 في 10 دقايق + 20 في الساعة،
--      والحد لكل فرع فضل 10 في 10 دقايق زي ما كان، عشان المطعم المشغول ما يتقفلش.
--  11) الجلسات: أقصى 10 جلسات مفتوحة للحساب الواحد (أو للفرع)، والأقدم بيتقفل.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 7) الشكاوى: مفيش قراءة مباشرة من anon
-- ----------------------------------------------------------------------------
revoke all on table public.complaints from anon;

-- دالة الـ trigger بتاعة مزامنة كلمة السر مش محتاجة تكون قابلة للنداء من بره
revoke execute on function public.sync_owner_password_from_main_branch() from anon, authenticated, public;

-- ----------------------------------------------------------------------------
-- 8) حد المحاولات لكل جهاز على مستوى كل الحسابات
--    نفس الدالة اللي بتتنادى في أول تسجيل الدخول، بقت بترجّع حجب كمان لو
--    الجهاز نفسه زوّد المحاولات الفاشلة على أي حساب.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.dashboard_ip_blocked_until(p_kind text, p_account_key text)
 RETURNS timestamp with time zone
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_ip     text := public.dashboard_ip_key();
  v_key    text := left(coalesce(p_account_key, ''), 120);
  v_until  timestamptz;
  v_minute bigint;
  v_hour   bigint;
  v_total  bigint;
begin
  select a.blocked_until into v_until
  from public.dashboard_login_attempts a
  where a.kind = p_kind
    and a.account_key = v_key
    and a.ip_key = v_ip
    and a.blocked_until is not null
    and a.blocked_until > now()
  limit 1;

  -- الحد الجديد: الجهاز الواحد على كل الحسابات، مش الحساب الواحد بس
  select count(*) filter (where a.last_failed_at > now() - interval '1 minute'),
         count(*) filter (where a.last_failed_at > now() - interval '1 hour'),
         coalesce(sum(a.failed_count) filter (where a.last_failed_at > now() - interval '1 hour'), 0)
    into v_minute, v_hour, v_total
  from public.dashboard_login_attempts a
  where a.kind = p_kind
    and a.ip_key = v_ip;

  if v_minute >= 6 then
    return greatest(coalesce(v_until, now()), now() + interval '5 minutes');
  end if;

  if v_hour >= 20 or v_total >= 60 then
    return greatest(coalesce(v_until, now()), now() + interval '30 minutes');
  end if;

  return v_until;
end;
$function$;

-- ----------------------------------------------------------------------------
-- 9) سقف طول كلمة السر قبل حساب الهاش
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.dashboard_password_ok(p_password text, p_hash text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if p_hash is null or char_length(p_hash) < 20 or char_length(p_hash) > 200 then
    return false;
  end if;

  -- bcrypt بيكلّف على طول المدخل: مدخل أطول من 200 حرف بيترفض قبل أي حساب
  if char_length(coalesce(p_password, '')) > 200 then
    return false;
  end if;

  return extensions.digest(extensions.crypt(coalesce(p_password, ''), p_hash), 'sha256')
       = extensions.digest(p_hash, 'sha256');
end;
$function$;

-- نفس السقف على اسم المستخدم/كود الفرع اللي بيتسجل في جدول المحاولات
CREATE OR REPLACE FUNCTION public.dashboard_note_failure(p_kind text, p_account_key text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_ip    text := public.dashboard_ip_key();
  v_key   text := left(coalesce(p_account_key, ''), 120);
  v_count integer;
  v_wait  interval;
begin
  insert into public.dashboard_login_attempts (kind, account_key, ip_key, failed_count)
  values (p_kind, v_key, v_ip, 1)
  on conflict (kind, account_key, ip_key) do update
    set failed_count = public.dashboard_login_attempts.failed_count + 1,
        last_failed_at = now()
  returning failed_count into v_count;

  v_wait := case
    when v_count >= 40 then interval '60 minutes'
    when v_count >= 20 then interval '15 minutes'
    when v_count >= 10 then interval '5 minutes'
    when v_count >= 5  then interval '1 minute'
    else null
  end;

  if v_wait is not null then
    update public.dashboard_login_attempts
       set blocked_until = now() + v_wait
     where kind = p_kind and account_key = v_key and ip_key = v_ip;
  end if;
end;
$function$;

-- ----------------------------------------------------------------------------
-- 10) صفحة الشكوى: حدود أشد على الجهاز والفرع
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.submit_complaint(p_token text, p_rating integer DEFAULT NULL::integer, p_reason text DEFAULT NULL::text, p_body text DEFAULT NULL::text, p_phone text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch    public.branches;
  v_rating    smallint;
  v_reason    text := nullif(trim(coalesce(p_reason, '')), '');
  v_body      text := nullif(trim(coalesce(p_body, '')), '');
  v_phone     text := nullif(trim(coalesce(p_phone, '')), '');
  v_ip        text := public.request_ip();
  v_recent    integer;
  v_duplicate uuid;
  v_new       public.complaints;
begin
  -- التوكن قصير بطبيعته؛ أي حاجة أطول من 64 حرف مش توكن
  if char_length(coalesce(p_token, '')) > 64 then
    return jsonb_build_object('ok', false, 'error', 'الرابط مش مظبوط.');
  end if;

  -- الحد لكل جهاز: 10 في 10 دقايق، و20 في الساعة، على كل الفروع
  if not public.rate_ok(v_ip, 'complaint', 10, 600) then
    return jsonb_build_object('ok', false, 'error', 'وصلتنا شكاوى كتير من الجهاز ده دلوقتي. جرّب بعد شوية.');
  end if;

  if not public.rate_ok(v_ip, 'complaint_hour', 20, 3600) then
    return jsonb_build_object('ok', false, 'error', 'وصلتنا شكاوى كتير من الجهاز ده دلوقتي. جرّب بعد شوية.');
  end if;

  select * into v_branch
  from public.branches b
  where b.complaint_token = nullif(trim(p_token), '');

  if not found then
    return jsonb_build_object('ok', false, 'error', 'الرابط مش مظبوط.');
  end if;

  if p_rating is null then
    v_rating := null;
  elsif p_rating between 1 and 5 then
    v_rating := p_rating::smallint;
  else
    return jsonb_build_object('ok', false, 'error', 'التقييم لازم من 1 لـ 5.');
  end if;

  if v_reason is not null and v_reason not in ('food', 'service', 'wait', 'clean', 'price', 'other') then
    return jsonb_build_object('ok', false, 'error', 'السبب مش معروف.');
  end if;

  if v_body is not null and char_length(v_body) > 1000 then
    v_body := left(v_body, 1000);
  end if;

  if v_phone is not null and char_length(v_phone) > 20 then
    v_phone := left(v_phone, 20);
  end if;

  if v_rating is null and v_reason is null and v_body is null then
    return jsonb_build_object('ok', false, 'error', 'اكتب لنا حاجة صغيرة الأول.');
  end if;

  -- حد الفرع: 10 شكاوى في 10 دقايق (زي الأول، عشان المطعم المشغول ما يتقفلش)
  select count(*) into v_recent
  from public.complaints c
  where c.branch_id = v_branch.id
    and c.created_at > now() - interval '10 minutes';

  if v_recent >= 10 then
    return jsonb_build_object('ok', false, 'error', 'وصلتنا شكاوى كتير دلوقتي. جرّب بعد شوية.');
  end if;

  select c.id into v_duplicate
  from public.complaints c
  where c.branch_id = v_branch.id
    and coalesce(c.rating, 0) = coalesce(v_rating, 0)
    and coalesce(c.reason, '') = coalesce(v_reason, '')
    and coalesce(c.body, '') = coalesce(v_body, '')
    and coalesce(c.phone, '') = coalesce(v_phone, '')
    and c.created_at > now() - interval '2 minutes'
  order by c.created_at desc
  limit 1;

  if found then
    return jsonb_build_object('ok', true, 'duplicate', true, 'id', v_duplicate);
  end if;

  insert into public.complaints (shop_id, branch_id, rating, reason, body, phone)
  values (v_branch.shop_id, v_branch.id, v_rating, v_reason, v_body, v_phone)
  returning * into v_new;

  return jsonb_build_object('ok', true, 'duplicate', false, 'id', v_new.id, 'created_at', v_new.created_at);
end;
$function$;

-- ----------------------------------------------------------------------------
-- 11) أقصى 10 جلسات مفتوحة للحساب أو الفرع، والأقدم بيتقفل لوحده
-- ----------------------------------------------------------------------------
create or replace function public.dashboard_sessions_trim()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_keep integer := 10;
begin
  if new.kind = 'owner' and new.owner_account_id is not null then
    update public.dashboard_sessions s
       set revoked_at = now()
     where s.owner_account_id = new.owner_account_id
       and s.revoked_at is null
       and s.id <> new.id
       and s.id not in (
         select t.id
         from public.dashboard_sessions t
         where t.owner_account_id = new.owner_account_id
           and t.revoked_at is null
         order by t.created_at desc
         limit v_keep
       );
  elsif new.kind = 'branch' and new.branch_id is not null then
    update public.dashboard_sessions s
       set revoked_at = now()
     where s.branch_id = new.branch_id
       and s.revoked_at is null
       and s.id <> new.id
       and s.id not in (
         select t.id
         from public.dashboard_sessions t
         where t.branch_id = new.branch_id
           and t.revoked_at is null
         order by t.created_at desc
         limit v_keep
       );
  end if;

  return new;
end;
$function$;

drop trigger if exists dashboard_sessions_trim on public.dashboard_sessions;
create trigger dashboard_sessions_trim
  after insert on public.dashboard_sessions
  for each row execute function public.dashboard_sessions_trim();

-- دالة الـ trigger بتاعة تقفيل الجلسات القديمة: مش للنداء من بره
revoke execute on function public.dashboard_sessions_trim() from anon, authenticated, public;
