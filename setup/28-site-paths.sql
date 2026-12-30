-- ============================================================================
-- EG SOFT — خطوة 28 من 34: مسارات حقيقية (/table، /order، /owner) بدل الـ#
--
-- الملف الأصلي في المستودع: egsoft-dashboard-site-paths.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — مسارات الموقع الحقيقية
-- ملف تكميلي، آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيغيّره:
--   1) روابط الموقع بقت مسارات حقيقية بدل الـ#:
--        /table/<token>   صفحة الطاولة (طاولة واحدة بس)
--        /order/<slug>    الدليفري والتيك أواي للمحل
--        /menu/<slug>     صفحة المنيو
--        /c/<token>       صفحة الشكوى
--        /owner           لوحة المالك
--      الأكواد القديمة (#/t/... و #/menu/.../order) لسه شغالة: الموقع بيحوّلها
--      للمسارات الجديدة أول ما تفتح، فالأكواد اللي اتطبع قبل كده ما بتبوظش.
--   2) public_site_base() بقت بتقرا عنوان الموقع من app_settings.public_site_url
--      بدل عنوان ثابت في الكود، فأي مشروع جديد بيطبع روابطه هو.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 0) عنوان الموقع: من الإعدادات، مش من الكود
-- ----------------------------------------------------------------------------
create or replace function public.public_site_base()
returns text
language sql
stable
security definer
set search_path to ''
as $function$
  select rtrim(coalesce((select s.value from public.app_settings s where s.key = 'public_site_url'), ''), '/')
$function$;

grant execute on function public.public_site_base() to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 1) روابط المنيو والدليفري
-- ----------------------------------------------------------------------------
create or replace function public.menu_url(p_slug text)
 returns text
 language sql
 stable
 security definer
 set search_path to ''
as $function$
  select case
    when coalesce(btrim(p_slug), '') = '' then null
    else public.public_site_base() || '/menu/' || p_slug
  end
$function$;

create or replace function public.menu_delivery_url(p_slug text)
 returns text
 language sql
 stable
 security definer
 set search_path to ''
as $function$
  select case
    when coalesce(btrim(p_slug), '') = '' then null
    else public.public_site_base() || '/order/' || p_slug
  end
$function$;

-- ----------------------------------------------------------------------------
-- 2) رابط الطاولة: /table/<token>
-- ----------------------------------------------------------------------------
create or replace function public.table_url(p_token text)
 returns text
 language sql
 stable
 security definer
 set search_path to ''
as $function$
  select public.public_site_base() || '/table/' || coalesce(p_token, '')
$function$;

revoke all on function public.menu_url(text) from public, anon, authenticated;
revoke all on function public.menu_delivery_url(text) from public, anon, authenticated;
revoke all on function public.table_url(text) from public, anon, authenticated;
grant execute on function public.menu_url(text) to anon, authenticated, service_role;
grant execute on function public.menu_delivery_url(text) to anon, authenticated, service_role;
grant execute on function public.table_url(text) to service_role;
