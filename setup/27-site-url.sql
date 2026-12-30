-- ============================================================================
-- EG SOFT — خطوة 27 من 34: عنوان الموقع: اللوحة بتقول للمشروع عنوانه أول دخول
--
-- الملف الأصلي في المستودع: egsoft-dashboard-site-url.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — عنوان الموقع على النت
-- ملف تكميلي، آمن لو اتنفّذ أكتر من مرة.
--
-- المشكلة اللي بيحلها: روابط المنيو وأكواد الطاولات وروابط الدليفري كلها بتتبني
-- من صف واحد في app_settings اسمه public_site_url. المشروع الجديد ما بيعرفش
-- عنوان موقعه، والملف اللي بيبني المشروع بيسيبه فاضي — فالأكواد بتطلع من غير رابط.
--
-- الحل: اللوحة نفسها بتقول للمشروع عنوانها أول مرة المالك بيدخل. هي عارفة
-- عنوانها من المتصفح، ومحتاجة الجلسة بس. لو العنوان اتغيّر (انتقل الموقع على
-- عنوان جديد) بتتحدّث لوحدها أول دخول بعده.
--
-- مش betrusted من المتصفح على طول: العنوان لازم يبقى http(s) لعنوان معروف،
-- والتحديث بيتسجل في app_settings.updated_at.
-- ============================================================================

create or replace function public.dashboard_set_public_site_url(p_token text, p_url text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_ids     uuid[] := public.dashboard_scoped_branch_ids(p_token, null);
  v_url     text   := rtrim(btrim(coalesce(p_url, '')), '/');
  v_current text;
begin
  if v_ids is null or cardinality(v_ids) = 0 then
    return jsonb_build_object('ok', false, 'error', 'الجلسة انتهت. سجّل الدخول تاني.');
  end if;

  if v_url !~* '^https?://[a-z0-9]([a-z0-9.-]*[a-z0-9])?(:[0-9]{1,5})?$' then
    return jsonb_build_object('ok', false, 'error', 'عنوان الموقع لازم يبدأ بـ https:// ويكون عنوان موقع صح.');
  end if;

  select coalesce(s.value, '') into v_current
  from public.app_settings s
  where s.key = 'public_site_url';

  if rtrim(btrim(coalesce(v_current, '')), '/') = v_url then
    return jsonb_build_object('ok', true, 'url', v_url, 'changed', false);
  end if;

  insert into public.app_settings (key, value, updated_at)
  values ('public_site_url', v_url, now())
  on conflict (key) do update set value = excluded.value, updated_at = now();

  return jsonb_build_object('ok', true, 'url', v_url, 'changed', true);
end;
$function$;

revoke all on function public.dashboard_set_public_site_url(text, text) from public, anon, authenticated;
grant execute on function public.dashboard_set_public_site_url(text, text) to anon, authenticated, service_role;
