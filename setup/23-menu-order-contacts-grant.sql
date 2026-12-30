-- ============================================================================
-- EG SOFT — خطوة 23 من 35: صلاحية push_branch_contacts للتطبيق (anon)
--
-- الملف الأصلي في المستودع: egsoft-dashboard-menu-order-contacts-grant.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — صلاحية رفع أرقام المطعم
-- ملف تكميلي صغير. بيتنفّذ بعد egsoft-dashboard-menu-orders.sql (20).
-- آمن لو اتنفّذ أكتر من مرة.
--
-- العيب اللي بيعالجه:
--   ملف 20 عمل push_branch_contacts واتقفلت على service_role بس، والتطبيق بيناديها
--   بالمفتاح المنشور (anon) زي باقي دوال الرفع. النتيجة على المشروع الشغال:
--   HTTP 401 «permission denied for function push_branch_contacts»، والتطبيق
--   بيوري للمالك «المشروع رفض المفتاح (401)» وهو بيحفظ أرقام المطعم.
--   ملف 20 اتصلّح، والملف ده بينفّذ نفس الصلاحية على المشاريع اللي عدّت 20
--   قبل التصليح، من غير ما تعيد تنفيذ الملف كله.
-- ============================================================================

begin;

revoke all on function public.push_branch_contacts(uuid, text, text, text, text) from public;
grant execute on function public.push_branch_contacts(uuid, text, text, text, text) to anon, authenticated, service_role;

commit;
