-- ============================================================================
-- EG SOFT — خطوة 13 من 31: حماية الدخول: المحاولات والحجب
--
-- الملف الأصلي في المستودع: egsoft-dashboard-login-guards.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — حماية تسجيل الدخول (حد المحاولات)
-- ملف تكميلي. بيتنفّذ بعد egsoft-dashboard-owner-login.sql و
-- egsoft-dashboard-branch-login.sql، لأن دوال الدخول هناك بتستخدمه.
-- آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) login_attempts: محاولات دخول الفرع من كل عنوان
--   2) dashboard_login_attempts: محاولات دخول الموقع، ومتى يتحجب الحساب
--   3) دوال القراءة والكتابة اللي دوال الدخول بتناديها
--
-- القواعد:
--   • العنوان بيتخزن كبصمة (sha256)، مش كنص، ومفيش أي بيانات عن الجهاز.
--   • الحجب مؤقت: بعد مدة بيترفع لوحده، والدخول الناجح بيمسح المحاولات.
--   • الحجب متعلق بالحساب + العنوان، عشان محاولات حد تانية ماتقفلش الحساب.
--
-- اتنقل من المشروع الشغال يوم 2026-12-28. أي تغيير هنا لازم يتنفّذ على المشروع
-- كمان، والعكس.
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- محاولات الدخول
-- ----------------------------------------------------------------------------
create sequence if not exists public.login_attempts_id_seq;

create table if not exists public.login_attempts (
  id          bigint not null default nextval('public.login_attempts_id_seq') primary key,
  ip          text not null,
  branch_code text,
  at          timestamptz not null default now()
);
alter sequence public.login_attempts_id_seq owned by public.login_attempts.id;
create index if not exists login_attempts_ip_idx on public.login_attempts (ip, at desc);

create table if not exists public.dashboard_login_attempts (
  kind            text not null,
  account_key     text not null,
  ip_key          text not null,
  failed_count    integer not null default 0,
  blocked_until   timestamptz,
  first_failed_at timestamptz not null default now(),
  last_failed_at  timestamptz not null default now(),
  primary key (kind, account_key, ip_key)
);
create index if not exists dashboard_login_attempts_blocked_idx
  on public.dashboard_login_attempts (kind, account_key, blocked_until);

alter table public.login_attempts enable row level security;
alter table public.dashboard_login_attempts enable row level security;
revoke all on public.login_attempts, public.dashboard_login_attempts from anon, authenticated;
grant all on public.login_attempts, public.dashboard_login_attempts to service_role;

-- ----------------------------------------------------------------------------
-- عنوان الطالب من هيدر الطلب (نفس فكرة request_ip)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.dashboard_request_ip()
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare h jsonb;
begin
  begin
    h := coalesce(current_setting('request.headers', true), '{}')::jsonb;
  exception when others then
    h := '{}'::jsonb;
  end;
  return coalesce(
    nullif(btrim(coalesce(h->>'x-forwarded-for', '')), ''),
    nullif(btrim(coalesce(h->>'x-real-ip', '')), ''),
    'unknown'
  );
end;
$function$;

grant execute on function public.dashboard_request_ip() to public, service_role;
-- ----------------------------------------------------------------------------
-- بصمة العنوان بدل العنوان نفسه
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.dashboard_ip_key()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select encode(extensions.digest(public.dashboard_request_ip(), 'sha256'), 'hex')
$function$;

grant execute on function public.dashboard_ip_key() to public, service_role;
-- ----------------------------------------------------------------------------
-- مقارنة كلمة السر بالهاش من غير ما تتخزن
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.dashboard_password_ok(p_password text, p_hash text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select p_hash is not null
     and extensions.digest(extensions.crypt(coalesce(p_password, ''), p_hash), 'sha256')
       = extensions.digest(p_hash, 'sha256')
$function$;

grant execute on function public.dashboard_password_ok(p_password text, p_hash text) to public, service_role;
-- ----------------------------------------------------------------------------
-- تسجيل محاولة دخول فاشلة، والحجب بعد عدد معين
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.dashboard_note_failure(p_kind text, p_account_key text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_ip    text := public.dashboard_ip_key();
  v_count integer;
  v_wait  interval;
begin
  insert into public.dashboard_login_attempts (kind, account_key, ip_key, failed_count)
  values (p_kind, p_account_key, v_ip, 1)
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
     where kind = p_kind and account_key = p_account_key and ip_key = v_ip;
  end if;
end;
$function$;

grant execute on function public.dashboard_note_failure(p_kind text, p_account_key text) to public, service_role;
-- ----------------------------------------------------------------------------
-- مسح المحاولات الفاشلة بعد دخول ناجح
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.dashboard_clear_failures(p_kind text, p_account_key text)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  delete from public.dashboard_login_attempts
  where kind = p_kind and account_key = p_account_key and ip_key = public.dashboard_ip_key()
$function$;

grant execute on function public.dashboard_clear_failures(p_kind text, p_account_key text) to public, service_role;
-- ----------------------------------------------------------------------------
-- لحد إمتى العنوان ده محجوب
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.dashboard_ip_blocked_until(p_kind text, p_account_key text)
 RETURNS timestamp with time zone
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select blocked_until
  from public.dashboard_login_attempts
  where kind = p_kind
    and account_key = p_account_key
    and ip_key = public.dashboard_ip_key()
    and blocked_until is not null
    and blocked_until > now()
$function$;

grant execute on function public.dashboard_ip_blocked_until(p_kind text, p_account_key text) to public, service_role;
-- ----------------------------------------------------------------------------
-- حد محاولات دخول الفرع من نفس العنوان
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.branch_login_allowed(p_ip text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select
    (select count(*) from public.login_attempts a where a.ip = p_ip and a.at > now() - interval '1 minute') < 10
    and
    (select count(*) from public.login_attempts a where a.ip = p_ip and a.at > now() - interval '1 hour') < 60
$function$;

revoke all on function public.branch_login_allowed(p_ip text) from public;
grant execute on function public.branch_login_allowed(p_ip text) to service_role;
-- ----------------------------------------------------------------------------
-- تسجيل محاولة دخول فرع
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.branch_login_note(p_ip text, p_branch_code text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  insert into public.login_attempts (ip, branch_code) values (p_ip, p_branch_code);
  if random() < 0.02 then
    delete from public.login_attempts where at < now() - interval '1 day';
  end if;
end;
$function$;

revoke all on function public.branch_login_note(p_ip text, p_branch_code text) from public;
grant execute on function public.branch_login_note(p_ip text, p_branch_code text) to service_role;
commit;
