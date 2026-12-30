# إعداد مشروع Supabase جديد — EG SOFT

المجلد ده بيبني قاعدة بيانات الموقع كاملة على مشروع Supabase فاضي: الجداول، والدوال،
وسياسات الحماية، والإعدادات، ووظايف الصيانة والتنظيف.

## طريقة التنفيذ

1. اعمل مشروع جديد على Supabase.
2. اقفل تأكيد الإيميل: **Authentication → Sign In / Providers → Email → Confirm email = Off**.
   من غير الخطوة دي أول حساب مالك مش هيتعمل، لأن الموقع بيسجّل الحساب بعد ما Supabase
   يدخّلك على طول.
3. افتح **SQL Editor → New query**.
4. نفّذ الملفات بالترتيب الرقمي من `01` لـ `36`: افتح الملف، انسخ اللي فيه،
   الصقه، واضغط **Run**، وبعدها اللي بعده. (أو الصق كل الملفات مرة واحدة بالترتيب — نفس النتيجة.)
5. خلاص. مفيش أي خطوة تانية على القاعدة.

كل ملف آمن لو اتنفّذ تاني: مفيش ملف بيمسح بيانات، والملفات بتستخدم
`if not exists` و`create or replace`، فإعادة التنفيذ بترجّع نفس النتيجة.

الملف الأول بيفعّل امتدادين Supabase محتاجهم: `pg_cron` للوظايف المجدولة و`pg_net`
لإشعارات Push. لو الاتنين مش متاحين على القاعدة (نسخة محلية مثلًا) الإعداد بيكمّل
عادي، والوظايف المجدولة بتتخطى بهدوء لحد ما الامتداد يتفعّل.

## اللي مش جزء من المجلد: مفاتيح المشروع

رابط المشروع والمفتاح المنشور (publishable) والمفتاح السري بيتولدوا مع المشروع الجديد نفسه،
ومش جزء من الملفات دي. بعد ما تخلّص:

- **الموقع**: حط الرابط والمفتاح المنشور في `config.json` اللي جنب `index.html` وقت الرفع
  (`supabaseUrl` و `supabasePublishableKey`).
- **البرنامج**: شغّل `connect-site.bat` اللي جنب البرنامج واكتب فيهم، أو حدّدهم في صفحة
  «مشروع الموقع» وقت التسطيب. الاتنين بيكتبوا نفس الملف (`site.ini`).
- مفتاح الخدمة (service_role) مش بيستخدمه الموقع ولا البرنامج، ومش لازم يتحط في أي حاجة.

## الملفات بالترتيب

| # | الملف | بيعمل إيه |
| --- | --- | --- |
| 1 | `01-schema.sql` | الجداول الأساسية: shops، branches، hourly_summaries، staff، attendance |
| 2 | `02-multitenant.sql` | المتاجر المتعددة وأكوادها |
| 3 | `03-branch-login.sql` | كلمة سر الفرع، وعمود branches.login_password_hash |
| 4 | `04-owner-login.sql` | حساب المالك وجلساته |
| 5 | `05-owner-branches.sql` | ربط المالك بفروعه |
| 6 | `06-sync.sql` | طلب الرفع من الموقع، وإعادة تعريف ingest_hourly_summary |
| 7 | `07-complaints.sql` | شكاوى العملاء من كود الفاتورة |
| 8 | `08-table-qr.sql` | طاولات الفرع وأكواد QR، app_settings، device_audit |
| 9 | `09-table-orders.sql` | طلبات الطاولات: claim/decide/release |
| 10 | `10-table-ordering.sql` | منيو الموقع، صفحة الطاولة، إرسال الطلب، إدارة الطاولات |
| 11 | `11-table-order-comments-charges.sql` | تعليق على كل سطر، والخدمة والضريبة، وعلامة الطاولة المشغولة |
| 12 | `12-menu-push.sql` | نشر المنيو: branches.menu_slug، push_menu، صفحة المنيو العامة |
| 13 | `13-login-guards.sql` | حماية الدخول: المحاولات والحجب |
| 14 | `14-subscriptions.sql` | إدارة المنصة والاشتراكات: platform_admins، signing_secrets، subscription_codes |
| 15 | `15-devices.sql` | أجهزة الفرع ونقلها وأكواد التنصيب |
| 16 | `16-maintenance.sql` | الصيانة: التقرير والتنظيف وتجميع الساعات القديمة |
| 17 | `17-current-functions.sql` | النسخة الشغالة من الدوال اللي عرّفتها الملفات الأولى أقدم |
| 18 | `18-owner-signup.sql` | حساب المالك: تسجيل، كود المطعم، ربط الفروع، أول مطعم من التطبيق |
| 19 | `19-retention.sql` | عمر الاحتفاظ ووظايف pg_cron |
| 20 | `20-menu-orders.sql` | طلبات المنيو (دليفري/تيك أواي) من كود QR |
| 21 | `21-menu-order-charges.sql` | خدمة وضريبة طلبات المنيو بنسب كل نوع طلب |
| 22 | `22-order-detail.sql` | تفاصيل الأوردر الملغي: طلب المالك وسؤال الجهاز وردّه |
| 23 | `23-menu-order-contacts-grant.sql` | صلاحية push_branch_contacts للتطبيق (anon) |
| 24 | `24-branch-remove.sql` | إزالة فرع من حساب المالك |
| 25 | `25-security-hardening.sql` | تقفيل الثغرات: RLS، وقفل الدوال الداخلية، وحدود المحاولات |
| 26 | `26-public-links.sql` | روابط المنيو والدليفري وأكواد الطاولات لكل فرع في نداء واحد |
| 27 | `27-site-url.sql` | عنوان الموقع: اللوحة بتقول للمشروع عنوانه أول دخول |
| 28 | `28-site-paths.sql` | مسارات حقيقية (/table، /order، /owner) بدل الـ# |
| 29 | `29-drawer.sql` | درج الكاشير: فتح وقفل لكل يوم، ورفعه من التطبيق |
| 30 | `30-discounts.sql` | egsoft-dashboard-discounts.sql |
| 31 | `31-complaints-session.sql` | egsoft-dashboard-complaints-session.sql |
| 32 | `32-menu-slugs.sql` | عنوان المنيو المقروء، والرابط القديم يفضل شغال |
| 33 | `33-order-push.sql` | إشعار المطبخ بالطلب الجديد فورًا (pg_net) |
| 34 | `34-purchases.sql` | egsoft-dashboard-purchases.sql |
| 35 | `35-purchases-drawer.sql` | egsoft-dashboard-purchases-drawer.sql |
| 36 | `36-purchases-in-dashboard-day.sql` | egsoft-dashboard-purchases-in-dashboard-day.sql |

## بعد التنفيذ: حاجتين اختياريتين لكل مشروع

- **إدارة المنصة**: `insert into public.platform_admins (email, note) values ('you@example.com', 'إدارة المنصة') on conflict (email) do nothing;`
  من غيرها لوحة المنصة وأكواد الاشتراك ما بيشتغلوش (والباقي شغال عادي).
- **سر توقيع أكواد الاشتراك**: الملفات بتعمله بقيمة عشوائية في `signing_secrets` باسم `subscription_v1`.
  تقدر تقراها وقت ما تحتاجها: `select secret from public.signing_secrets where name = 'subscription_v1';`

## الملف الواحد

`egsoft-setup.sql` في جذر المستودع فيه نفس الملفات دي بالترتيب في ملف واحد، للي بيحب يلصق مرة واحدة.
الملف ده ومجلد `setup/` بيتولّدوا من نفس المصدر:

```
npm run build:setup-sql
```
