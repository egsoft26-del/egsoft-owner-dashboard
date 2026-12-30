#!/usr/bin/env node
// npm run build:setup-sql
//
// بيجمع كل ملفات SQL بتاعة المشروع في ملف واحد: egsoft-setup.sql
// الملف ده هو اللي بيتلصق مرة واحدة في محرر SQL على مشروع Supabase فاضي وبيتنفّذ مرة واحدة.
// الترتيب هو نفسه اللي في README و scripts/security/sql-order.mjs — مفيش ترتيب تاني هنا.
// أي ملف جديد في الجذر لازم يتضاف في SETUP_FILES، والبناء بيفشل لو نسيت واحد.
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { SQL_ORDER } from './security/sql-order.mjs'

const HERE = path.dirname(fileURLToPath(import.meta.url))
const REPO = path.resolve(HERE, '..')

// الملفان دول اتعملوا بعد ما ترتيب الأمان اتكتب، ولسه مش في SQL_ORDER:
// عنوان المنيو المقروء، وإشعار المطبخ بالطلب الجديد (pg_net).
const EXTRA = ['egsoft-dashboard-menu-slugs.sql', 'egsoft-dashboard-order-push.sql', 'egsoft-dashboard-purchases.sql', 'egsoft-dashboard-purchases-drawer.sql']

const SETUP_FILES = [...SQL_ORDER, ...EXTRA]

// وصف قصير لكل ملف، بيتكتب فوقه في الملف النهائي عشان اللي بيقرا يعرف كل جزء بيعمل إيه.
const WHAT = {
  'egsoft-dashboard-schema.sql': 'الجداول الأساسية: shops، branches، hourly_summaries، staff، attendance',
  'egsoft-dashboard-multitenant.sql': 'المتاجر المتعددة وأكوادها',
  'egsoft-dashboard-branch-login.sql': 'كلمة سر الفرع، وعمود branches.login_password_hash',
  'egsoft-dashboard-owner-login.sql': 'حساب المالك وجلساته',
  'egsoft-dashboard-owner-branches.sql': 'ربط المالك بفروعه',
  'egsoft-dashboard-sync.sql': 'طلب الرفع من الموقع، وإعادة تعريف ingest_hourly_summary',
  'egsoft-dashboard-complaints.sql': 'شكاوى العملاء من كود الفاتورة',
  'egsoft-dashboard-table-qr.sql': 'طاولات الفرع وأكواد QR، app_settings، device_audit',
  'egsoft-dashboard-table-orders.sql': 'طلبات الطاولات: claim/decide/release',
  'egsoft-dashboard-table-ordering.sql': 'منيو الموقع، صفحة الطاولة، إرسال الطلب، إدارة الطاولات',
  'egsoft-dashboard-table-order-comments-charges.sql': 'تعليق على كل سطر، والخدمة والضريبة، وعلامة الطاولة المشغولة',
  'egsoft-dashboard-menu-push.sql': 'نشر المنيو: branches.menu_slug، push_menu، صفحة المنيو العامة',
  'egsoft-dashboard-login-guards.sql': 'حماية الدخول: المحاولات والحجب',
  'egsoft-dashboard-subscriptions.sql': 'إدارة المنصة والاشتراكات: platform_admins، signing_secrets، subscription_codes',
  'egsoft-dashboard-devices.sql': 'أجهزة الفرع ونقلها وأكواد التنصيب',
  'egsoft-dashboard-maintenance.sql': 'الصيانة: التقرير والتنظيف وتجميع الساعات القديمة',
  'egsoft-dashboard-current-functions.sql': 'النسخة الشغالة من الدوال اللي عرّفتها الملفات الأولى أقدم',
  'egsoft-dashboard-owner-signup.sql': 'حساب المالك: تسجيل، كود المطعم، ربط الفروع، أول مطعم من التطبيق',
  'egsoft-dashboard-retention.sql': 'عمر الاحتفاظ ووظايف pg_cron',
  'egsoft-dashboard-menu-orders.sql': 'طلبات المنيو (دليفري/تيك أواي) من كود QR',
  'egsoft-dashboard-menu-order-charges.sql': 'خدمة وضريبة طلبات المنيو بنسب كل نوع طلب',
  'egsoft-dashboard-order-detail.sql': 'تفاصيل الأوردر الملغي: طلب المالك وسؤال الجهاز وردّه',
  'egsoft-dashboard-menu-order-contacts-grant.sql': 'صلاحية push_branch_contacts للتطبيق (anon)',
  'egsoft-dashboard-branch-remove.sql': 'إزالة فرع من حساب المالك',
  'egsoft-dashboard-security-hardening.sql': 'تقفيل الثغرات: RLS، وقفل الدوال الداخلية، وحدود المحاولات',
  'egsoft-dashboard-public-links.sql': 'روابط المنيو والدليفري وأكواد الطاولات لكل فرع في نداء واحد',
  'egsoft-dashboard-menu-slugs.sql': 'عنوان المنيو المقروء، والرابط القديم يفضل شغال',
  'egsoft-dashboard-order-push.sql': 'إشعار المطبخ بالطلب الجديد فورًا (pg_net)',
  'egsoft-dashboard-site-url.sql': 'عنوان الموقع: اللوحة بتقول للمشروع عنوانه أول دخول',
  'egsoft-dashboard-site-paths.sql': 'مسارات حقيقية (/table، /order، /owner) بدل الـ#',
  'egsoft-dashboard-drawer.sql': 'درج الكاشير: فتح وقفل لكل يوم، ورفعه من التطبيق'
}

// أي ملف egsoft-dashboard-*.sql في الجذر مش في القايمة دي معناه إن الملف النهائي ناقصه حاجة.
const missing = fs.readdirSync(REPO)
  .filter((name) => /^egsoft-dashboard-.*\.sql$/.test(name))
  .filter((name) => !SETUP_FILES.includes(name))
if (missing.length) {
  console.error('ملفات SQL مش داخلة في الملف الواحد: ' + missing.join(', '))
  console.error('ضيفها في SETUP_FILES في scripts/build-setup-sql.mjs بالترتيب الصح.')
  process.exit(1)
}

const read = (name) => {
  const full = path.join(REPO, name)
  if (!fs.existsSync(full)) throw new Error('ملف SQL مش موجود: ' + name)
  return fs.readFileSync(full, 'utf8').replace(/^\uFEFF/, '').trimEnd()
}

const line = '-- ' + '='.repeat(76)

const header = `${line}
-- EG SOFT — إعداد مشروع Supabase كامل من الصفر
--
-- الملف ده بيبني قاعدة بيانات الموقع كاملة على مشروع Supabase فاضي:
-- الجداول، والدوال، وسياسات الحماية (RLS)، والإعدادات بقيمها الافتراضية.
--
-- طريقة الاستخدام (مرة واحدة على مشروع فاضي):
--   1. افتح مشروع Supabase → SQL Editor → New query.
--   2. الصق الملف كله زي ما هو، واضغط Run.
--   3. استنى لحد ما يخلص (حوالي 20-40 ثانية)، وبعدها مفيش أي خطوة تانية.
--   4. بعد كده اربط الموقع بالتطبيق: الموقع بياخد رابط المشروع والمفتاح المنشور،
--      والتطبيق بياخد نفس الحاجتين من ملف الإعداد أو من شاشة أول تشغيل.
--
-- ملاحظات:
--   • الملف آمن لو اتنفّذ تاني: بيستخدم if not exists / create or replace.
--     الاستثناء الوحيد هو أول جزء (الجداول الأساسية) اللي مصمم لمشروع فاضي.
--   • المفتاح اللي الموقع والتطبيق بيستخدموه هو المفتاح المنشور (publishable/anon) بس.
--     مفيش أي مفتاح خدمة (service_role) في الموقع ولا في التطبيق.
--   • الحاجتين اللي كل مشروع بيظبطهم بنفسه (اختياري):
--       - إيميل إدارة المنصة في platform_admins (اللي بيشوف كل المتاجر ويصدر أكواد الاشتراك).
--       - سر توقيع أكواد الاشتراك في signing_secrets باسم subscription_v1 — الملف بيعمله
--         بقيمة عشوائية لو مش موجود، وتقدر تقراها من الجدول وقت ما تحتاجها.
--     من غيرهم الموقع شغال عادي، بس لوحة المنصة وأكواد الاشتراك ما بيشتغلوش.
--
-- الملف ده متولّد من ${SETUP_FILES.length} ملف في المستودع بنفس ترتيب README.
-- متعدّلوش بإيدك: عدّل الملف الأصلي وبعدها شغّل npm run build:setup-sql.
${line}

-- pgcrypto: الدوال بتستخدم extensions.crypt و extensions.digest. موجود على Supabase،
-- والسطرين دول بيضمنوه لو المشروع جديد تمامًا (المخطط الأول، وبعده الامتداد جواه).
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
`

const footer = `
${line}
-- سر توقيع أكواد الاشتراك: قيمة عشوائية لكل مشروع، وبتفضل زي ما هي لو الملف اتنفّذ تاني.
insert into public.signing_secrets (name, secret)
values ('subscription_v1', encode(extensions.gen_random_bytes(32), 'hex'))
on conflict (name) do nothing;

${line}
-- خلاص. المشروع جاهز.
--
-- اختياري: إدارة المنصة (لو هتستخدم لوحة المنصة وأكواد الاشتراك).
-- شيل علامة -- من السطرين دول وحط إيميلك، وبعدها نفّذهم لوحدهم:
-- insert into public.platform_admins (email, note) values ('you@example.com', 'إدارة المنصة')
--   on conflict (email) do nothing;
--
-- سر توقيع أكواد الاشتراك: الملف عمله بقيمة عشوائية لو مكانش موجود.
-- تقدر تقراها وقت ما تحتاجها بـ: select secret from public.signing_secrets where name = 'subscription_v1';
${line}
`

const parts = [header]
SETUP_FILES.forEach((name, index) => {
  parts.push(`
${line}
-- [${index + 1}/${SETUP_FILES.length}] ${name}
-- ${WHAT[name] || ''}
${line}
`)
  parts.push(read(name))
  parts.push('\n')
})
parts.push(footer)

// ---------------------------------------------------------------------------
// مجلد الإعداد: كل ملف لوحده برقمه، بنفس الترتيب. ده اللي بيتنفّذ ملف ورا ملف
// على مشروع جديد، وكل ملف فيه سطر في README بيقول بيعمل إيه.
// ---------------------------------------------------------------------------
const setupDir = path.join(REPO, 'setup')
fs.rmSync(setupDir, { recursive: true, force: true })
fs.mkdirSync(setupDir, { recursive: true })

const pad = (n) => String(n).padStart(2, '0')
const fileNames = []
SETUP_FILES.forEach((name, index) => {
  const target = pad(index + 1) + '-' + name.replace(/^egsoft-dashboard-/, '')
  fileNames.push(target)
  const banner = `${line}
-- EG SOFT — خطوة ${index + 1} من ${SETUP_FILES.length}: ${WHAT[name] || name}
--
-- الملف الأصلي في المستودع: ${name}
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
${line}
`
  fs.writeFileSync(path.join(setupDir, target), banner + '\n' + read(name) + '\n', 'utf8')
})

const readme = `# إعداد مشروع Supabase جديد — EG SOFT

المجلد ده بيبني قاعدة بيانات الموقع كاملة على مشروع Supabase فاضي: الجداول، والدوال،
وسياسات الحماية، والإعدادات، ووظايف الصيانة والتنظيف.

## طريقة التنفيذ

1. اعمل مشروع جديد على Supabase.
2. اقفل تأكيد الإيميل: **Authentication → Sign In / Providers → Email → Confirm email = Off**.
   من غير الخطوة دي أول حساب مالك مش هيتعمل، لأن الموقع بيسجّل الحساب بعد ما Supabase
   يدخّلك على طول.
3. افتح **SQL Editor → New query**.
4. نفّذ الملفات بالترتيب الرقمي من \`01\` لـ \`${pad(SETUP_FILES.length)}\`: افتح الملف، انسخ اللي فيه،
   الصقه، واضغط **Run**، وبعدها اللي بعده. (أو الصق كل الملفات مرة واحدة بالترتيب — نفس النتيجة.)
5. خلاص. مفيش أي خطوة تانية على القاعدة.

كل ملف آمن لو اتنفّذ تاني: مفيش ملف بيمسح بيانات، والملفات بتستخدم
\`if not exists\` و\`create or replace\`، فإعادة التنفيذ بترجّع نفس النتيجة.

الملف الأول بيفعّل امتدادين Supabase محتاجهم: \`pg_cron\` للوظايف المجدولة و\`pg_net\`
لإشعارات Push. لو الاتنين مش متاحين على القاعدة (نسخة محلية مثلًا) الإعداد بيكمّل
عادي، والوظايف المجدولة بتتخطى بهدوء لحد ما الامتداد يتفعّل.

## اللي مش جزء من المجلد: مفاتيح المشروع

رابط المشروع والمفتاح المنشور (publishable) والمفتاح السري بيتولدوا مع المشروع الجديد نفسه،
ومش جزء من الملفات دي. بعد ما تخلّص:

- **الموقع**: حط الرابط والمفتاح المنشور في \`config.json\` اللي جنب \`index.html\` وقت الرفع
  (\`supabaseUrl\` و \`supabasePublishableKey\`).
- **البرنامج**: شغّل \`connect-site.bat\` اللي جنب البرنامج واكتب فيهم، أو حدّدهم في صفحة
  «مشروع الموقع» وقت التسطيب. الاتنين بيكتبوا نفس الملف (\`site.ini\`).
- مفتاح الخدمة (service_role) مش بيستخدمه الموقع ولا البرنامج، ومش لازم يتحط في أي حاجة.

## الملفات بالترتيب

| # | الملف | بيعمل إيه |
| --- | --- | --- |
${SETUP_FILES.map((name, index) => `| ${index + 1} | \`${fileNames[index]}\` | ${WHAT[name] || name} |`).join('\n')}

## بعد التنفيذ: حاجتين اختياريتين لكل مشروع

- **إدارة المنصة**: \`insert into public.platform_admins (email, note) values ('you@example.com', 'إدارة المنصة') on conflict (email) do nothing;\`
  من غيرها لوحة المنصة وأكواد الاشتراك ما بيشتغلوش (والباقي شغال عادي).
- **سر توقيع أكواد الاشتراك**: الملفات بتعمله بقيمة عشوائية في \`signing_secrets\` باسم \`subscription_v1\`.
  تقدر تقراها وقت ما تحتاجها: \`select secret from public.signing_secrets where name = 'subscription_v1';\`

## الملف الواحد

\`egsoft-setup.sql\` في جذر المستودع فيه نفس الملفات دي بالترتيب في ملف واحد، للي بيحب يلصق مرة واحدة.
الملف ده ومجلد \`setup/\` بيتولّدوا من نفس المصدر:

\`\`\`
npm run build:setup-sql
\`\`\`
`
fs.writeFileSync(path.join(setupDir, 'README.md'), readme, 'utf8')
console.log(`اتكتب مجلد setup/ — ${SETUP_FILES.length} ملف + README.`)

const out = path.join(REPO, 'egsoft-setup.sql')
fs.writeFileSync(out, parts.join('\n'), 'utf8')
const bytes = fs.statSync(out).size
console.log(`اتكتب ${path.relative(REPO, out)} — ${SETUP_FILES.length} ملف، ${(bytes / 1024).toFixed(0)} كيلوبايت، ${fs.readFileSync(out, 'utf8').split('\n').length} سطر.`)
