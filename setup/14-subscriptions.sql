-- ============================================================================
-- EG SOFT — خطوة 14 من 34: إدارة المنصة والاشتراكات: platform_admins، signing_secrets، subscription_codes
--
-- الملف الأصلي في المستودع: egsoft-dashboard-subscriptions.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — الاشتراكات وإدارة المنصة
-- ملف تكميلي. بيتنفّذ بعد egsoft-dashboard-owner-login.sql (لأن الإدارة بتتعرف
-- بحساب الموقع) وقبل egsoft-dashboard-devices.sql (لأن أدوات الإدارة بتستخدم
-- is_platform_admin).
-- آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) platform_admins: إيميلات إدارة المنصة
--   2) signing_secrets: سر توقيع أكواد الاشتراك
--   3) subscription_codes: الأكواد الصادرة لكل فرع وشهر
--   4) is_platform_admin وget_subscription_secret
--   5) issue_subscription_code وlist_subscription_codes
--   6) branch_subscription_ok وenforce_branch_subscription + التريجر اللي بيرفض
--      رفع الساعات من فرع اشتراكه خلص (لما الحماية تكون مفتوحة في الإعدادات)
--   7) create_branch_for_owner وlist_branch_menus
--
-- القواعد:
--   • إدارة المنصة بتتعرف بالإيميل من توكن الدخول، ومفيش أي علم في الكود.
--   • سر التوقيع مش في الملفات: بيتحط لكل مشروع لوحده، والدوال بتقراه من
--     signing_secrets. لو مفيش سر، get_subscription_secret بترجّع فراغ.
--   • الحماية مقفولة افتراضيًا: enforce_branch_subscription بيقرا المفتاح
--     enforce_subscription من app_settings، ولو مش موجود مابيرفضش حاجة.
--   • الكود صالح لشهر واحد، وبيتقفل بكوده (branch_code) مش بمعرّفه.
--
-- اتنقل من المشروع الشغال يوم 2026-12-28. أي تغيير هنا لازم يتنفّذ على المشروع
-- كمان، والعكس.
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- إدارة المنصة والاشتراكات
-- ----------------------------------------------------------------------------
create table if not exists public.platform_admins (
  email    text primary key,
  note     text,
  added_at timestamptz not null default now()
);

-- السر نفسه مش في الملف: بيتحط لكل مشروع لوحده، والدوال بتقراه من هنا.
create table if not exists public.signing_secrets (
  name       text primary key,
  secret     text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.subscription_codes (
  id              uuid primary key default gen_random_uuid(),
  branch_code     text not null,
  branch_id       uuid references public.branches (id) on delete set null,
  period_month    date not null,
  expires_on      date not null,
  code            text not null,
  issued_by       uuid references auth.users (id) on delete set null,
  issued_by_email text,
  issued_at       timestamptz not null default now(),
  revoked_at      timestamptz
);
create index if not exists subscription_codes_branch_idx
  on public.subscription_codes (upper(branch_code), issued_at desc);

alter table public.platform_admins enable row level security;
alter table public.signing_secrets enable row level security;
alter table public.subscription_codes enable row level security;
revoke all on public.platform_admins, public.signing_secrets, public.subscription_codes from anon, authenticated;
grant all on public.platform_admins, public.signing_secrets, public.subscription_codes to service_role;

-- ----------------------------------------------------------------------------
-- الحساب ده من إدارة المنصة ولا لأ
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.is_platform_admin()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1
    from public.platform_admins a
    where lower(a.email) = lower(coalesce(auth.jwt() ->> 'email', ''))
  )
$function$;

revoke all on function public.is_platform_admin() from public;
grant execute on function public.is_platform_admin() to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- سر توقيع أكواد الاشتراك (لإدارة المنصة بس)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_subscription_secret()
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_secret text;
begin
  if not public.is_platform_admin() then
    raise exception 'مش متاح للحساب ده' using errcode = '42501';
  end if;
  select s.secret into v_secret from public.signing_secrets s where s.name = 'subscription_v1';
  return v_secret;
end;
$function$;

revoke all on function public.get_subscription_secret() from public;
grant execute on function public.get_subscription_secret() to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- إصدار كود اشتراك لفرع عن شهر
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.issue_subscription_code(p_branch_code text, p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_code        text := upper(trim(coalesce(p_branch_code, '')));
  v_month       date;
  v_expires     date;
  v_secret      text;
  v_stamp       text;
  v_sig         text;
  v_full        text;
  v_branch_id   uuid;
  v_email       text;
  v_row         public.subscription_codes;
begin
  if not public.is_platform_admin() then
    raise exception 'مش متاح للحساب ده' using errcode = '42501';
  end if;

  if v_code = '' then
    raise exception 'اكتب كود الفرع';
  end if;

  if p_month is null then
    raise exception 'اختار الشهر';
  end if;

  v_month   := date_trunc('month', p_month)::date;
  v_expires := (v_month + interval '1 month' - interval '1 day')::date;
  v_stamp   := to_char(v_expires, 'YYYYMMDD');

  select s.secret into v_secret from public.signing_secrets s where s.name = 'subscription_v1';
  if v_secret is null then
    raise exception 'مفتاح التوقيع مش موجود';
  end if;

  v_sig  := upper(substr(encode(extensions.hmac('EGS1|' || v_code || '|' || v_stamp, v_secret, 'sha256'), 'hex'), 1, 16));
  v_full := 'EGS1-' || v_code || '-' || v_stamp || '-' || v_sig;

  select b.id into v_branch_id from public.branches b where upper(b.code) = v_code limit 1;
  select u.email into v_email from auth.users u where u.id = auth.uid();

  insert into public.subscription_codes (branch_code, branch_id, period_month, expires_on, code, issued_by, issued_by_email)
  values (v_code, v_branch_id, v_month, v_expires, v_full, auth.uid(), v_email)
  returning * into v_row;

  return jsonb_build_object(
    'ok', true,
    'id', v_row.id,
    'branch_code', v_row.branch_code,
    'branch_found', v_branch_id is not null,
    'period_month', v_row.period_month,
    'expires_on', v_row.expires_on,
    'code', v_row.code,
    'issued_at', v_row.issued_at,
    'issued_by_email', v_row.issued_by_email
  );
end;
$function$;

revoke all on function public.issue_subscription_code(p_branch_code text, p_month date) from public;
grant execute on function public.issue_subscription_code(p_branch_code text, p_month date) to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- آخر أكواد الاشتراك الصادرة
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.list_subscription_codes(p_limit integer DEFAULT 200)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_limit integer := least(greatest(coalesce(p_limit, 200), 1), 500);
  v_rows  jsonb;
begin
  if not public.is_platform_admin() then
    raise exception 'مش متاح للحساب ده' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(row_to_json(t) order by t.issued_at desc), '[]'::jsonb)
  into v_rows
  from (
    select c.id, c.branch_code, c.period_month, c.expires_on, c.code,
           c.issued_at, c.issued_by_email, c.revoked_at,
           (c.expires_on < (now() at time zone 'utc')::date) as expired,
           b.name as branch_name
    from public.subscription_codes c
    left join public.branches b on b.id = c.branch_id
    order by c.issued_at desc
    limit v_limit
  ) t;

  return v_rows;
end;
$function$;

revoke all on function public.list_subscription_codes(p_limit integer) from public;
grant execute on function public.list_subscription_codes(p_limit integer) to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- الفرع مشترك لحد النهارده ولا لأ
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.branch_subscription_ok(p_branch_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1
    from public.subscription_codes c
    join public.branches b on upper(b.code) = upper(c.branch_code)
    where b.id = p_branch_id
      and c.revoked_at is null
      and c.expires_on >= (now() at time zone 'utc')::date
  )
$function$;

revoke all on function public.branch_subscription_ok(p_branch_id uuid) from public;
grant execute on function public.branch_subscription_ok(p_branch_id uuid) to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- تريجر: بيرفض رفع الساعات من فرع اشتراكه خلص، لما الحماية تكون مفتوحة
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.enforce_branch_subscription()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_on text;
begin
  select s.value into v_on from public.app_settings s where s.key = 'enforce_subscription';
  if coalesce(v_on, 'false') <> 'true' then
    return new;
  end if;

  if public.branch_subscription_ok(new.branch_id) then
    return new;
  end if;

  raise exception 'اشتراك الفرع ده منتهي أو مش متسجل. راجع صاحب النظام.' using errcode = '42501';
end;
$function$;

grant execute on function public.enforce_branch_subscription() to public, anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- إدارة المنصة: تشغيل أو إيقاف كود التنصيب لمحل
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_set_shop_install_required(p_shop_code text, p_on boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_shop public.shops;
begin
  if to_regclass('public.platform_admins') is null then
    raise exception 'شغّل ملف أكواد الاشتراك (subscription-codes) الأول';
  end if;

  if not exists (
    select 1 from public.platform_admins a
    where lower(a.email) = lower(coalesce(auth.jwt() ->> 'email', ''))
  ) then
    raise exception 'مش متاح للحساب ده' using errcode = '42501';
  end if;

  select * into v_shop from public.shops s where upper(s.code) = upper(trim(coalesce(p_shop_code, '')));
  if not found then
    raise exception 'كود المتجر غلط';
  end if;

  update public.shops set require_install_code = coalesce(p_on, false) where id = v_shop.id;

  return jsonb_build_object('ok', true, 'shop_code', v_shop.code, 'require_install_code', coalesce(p_on, false));
end;
$function$;

revoke all on function public.admin_set_shop_install_required(p_shop_code text, p_on boolean) from public;
grant execute on function public.admin_set_shop_install_required(p_shop_code text, p_on boolean) to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- صاحب المحل يضيف فرع لنفسه
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_branch_for_owner(p_name text, p_currency text DEFAULT 'EGP'::text, p_timezone text DEFAULT 'Africa/Cairo'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid    uuid := auth.uid();
  v_shop   public.shops;
  v_branch public.branches;
  v_code   text;
  v_cur    text := upper(coalesce(nullif(trim(p_currency), ''), 'EGP'));
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;
  if coalesce(trim(p_name), '') = '' then
    raise exception 'اكتب اسم الفرع';
  end if;
  if v_cur not in ('EGP', 'SAR') then
    raise exception 'العملة لازم تكون EGP أو SAR';
  end if;

  select * into v_shop from public.shops s where s.owner_id = v_uid limit 1;
  if not found then
    raise exception 'مفيش متجر مربوط بحسابك';
  end if;

  v_code := public.new_install_code();

  insert into public.branches (shop_id, name, currency, timezone, owner_id, install_code, install_code_created_at)
  values (v_shop.id, trim(p_name), v_cur, coalesce(nullif(trim(p_timezone), ''), 'Africa/Cairo'), v_uid, v_code, now())
  returning * into v_branch;

  return jsonb_build_object(
    'ok', true,
    'branch_id', v_branch.id,
    'branch_code', v_branch.code,
    'install_code', v_code,
    'install_code_required', v_shop.require_install_code
  );
end;
$function$;

revoke all on function public.create_branch_for_owner(p_name text, p_currency text, p_timezone text) from public;
grant execute on function public.create_branch_for_owner(p_name text, p_currency text, p_timezone text) to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- روابط منيو الفروع لصاحب المحل
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.list_branch_menus()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid  uuid := auth.uid();
  v_rows jsonb;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;

  select coalesce(jsonb_agg(row_to_json(t) order by t.created_at), '[]'::jsonb)
  into v_rows
  from (
    select b.id, b.name, b.menu_slug,
           public.menu_url(b.menu_slug) as menu_url,
           coalesce(m.menu_revision, 0) as revision,
           coalesce(m.is_published, false) as is_published,
           coalesce(m.source_updated_at, m.received_at) as updated_at,
           (select count(*) from public.menu_items i where i.branch_id = b.id) as items_count,
           b.created_at
    from public.branches b
    left join public.menus m on m.branch_id = b.id
    where b.id in (select public.current_owner_branch_ids())
  ) t;

  return v_rows;
end;
$function$;

revoke all on function public.list_branch_menus() from public;
grant execute on function public.list_branch_menus() to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- التريجر اللي بيرفض رفع الساعات من فرع اشتراكه خلص (لما الحماية مفتوحة)
-- بعد تعريف الدالة، وإلا الإنشاء بيفشل.
-- ----------------------------------------------------------------------------
drop trigger if exists hourly_summaries_subscription_check on public.hourly_summaries;
create trigger hourly_summaries_subscription_check
  before insert or update on public.hourly_summaries
  for each row execute function public.enforce_branch_subscription();

commit;
