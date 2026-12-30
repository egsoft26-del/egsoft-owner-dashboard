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
const EXTRA = ['egsoft-dashboard-menu-slugs.sql', 'egsoft-dashboard-order-push.sql', 'egsoft-dashboard-purchases.sql', 'egsoft-dashboard-purchases-drawer.sql', 'egsoft-dashboard-purchases-in-dashboard-day.sql']

const SETUP_FILES = [...SQL_ORDER, ...EXTRA]

// ---------------------------------------------------------------------------
// حارس التحميل الزائد: لو المشروع فيه نسخة قديمة من دالة بنفس الاسم بمعاملات
// مختلفة (زي push_purchases اللي اتضاف لها p_business_date)، Supabase بيعمل
// overload وبيبقى النداء بـPGRST202 أو بيروح للنسخة القديمة. قبل كل
// create or replace function بنمسح أي نسخة تانية بنفس الاسم ومعاملات مختلفة.
const TYPE_ALIASES = {
  timestamptz: 'timestamp with time zone',
  timestamp: 'timestamp without time zone',
  int: 'integer', int4: 'integer', int8: 'bigint',
  bool: 'boolean', float8: 'double precision', varchar: 'character varying'
}

function splitArgs(args) {
  const parts = []
  let depth = 0
  let current = ''
  for (const ch of args) {
    if (ch === '(' || ch === '[') depth += 1
    if (ch === ')' || ch === ']') depth -= 1
    if (ch === ',' && depth === 0) { parts.push(current); current = ''; continue }
    current += ch
  }
  if (current.trim()) parts.push(current)
  return parts.map((part) => part.trim()).filter(Boolean)
}

function argTypes(args) {
  return splitArgs(args).map((part) => {
    const withoutDefault = part.split(/\s+default\s+/i)[0].trim()
    const tokens = withoutDefault.split(/\s+/)
    // أول كلمة اسم المعامل، والباقي نوعه. لو المعامل من غير اسم، أول كلمة هي النوع.
    const knownTypes = ['uuid', 'text', 'jsonb', 'json', 'boolean', 'bool', 'integer', 'int', 'bigint', 'numeric', 'date', 'timestamptz', 'timestamp', 'time', 'double', 'real', 'smallint', 'bytea', 'varchar']
    const first = tokens[0].toLowerCase().replace(/\[.*/, '')
    const type = knownTypes.includes(first) ? tokens.join(' ') : tokens.slice(1).join(' ')
    const normalized = type.replace(/\s+/g, ' ').trim()
    const base = normalized.replace(/\[\]$/, '')
    const alias = TYPE_ALIASES[base.toLowerCase()]
    return alias ? normalized.replace(base, alias) : normalized
  })
}

function withOverloadGuards(sql) {
  const pattern = /create\s+or\s+replace\s+function\s+(?:public\.|"public"\.)?"?([a-zA-Z_][a-zA-Z0-9_]*)"?\s*\(/gi
  let out = ''
  let last = 0
  let match
  while ((match = pattern.exec(sql))) {
    const name = match[1].toLowerCase()
    // معاملات الدالة: من القوس اللي بعد الاسم لحد القوس اللي بيقفله
    let depth = 1
    let index = pattern.lastIndex
    let args = ''
    while (index < sql.length && depth > 0) {
      const ch = sql[index]
      if (ch === '(') depth += 1
      if (ch === ')') depth -= 1
      if (depth > 0) args += ch
      index += 1
    }
    const types = argTypes(args)
    const literal = types.length ? types.map((type) => "'" + type.replace(/'/g, "''") + "'").join(',') : ''
    const guard = `-- حارس: نسخة واحدة بس من public.${name} بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := ${types.length ? 'array[' + literal + ']' : "array[]::text[]"};
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = '${name}'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

`
    out += sql.slice(last, match.index) + guard + sql.slice(match.index, index)
    last = index
    pattern.lastIndex = index
  }
  out += sql.slice(last)
  return out
}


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

// في الآخر: أي دالة اتعملت من جديد في الملف ده بترجع بصلاحية PUBLIC الافتراضية،
// فبنقفل PUBLIC على كل دوال المخطط مرة واحدة. المنح الصريح لـ anon/authenticated
// اللي الملفات عملته بيفضل زي ما هو.
const closePublicExecute = `
${line}
-- قفل EXECUTE عن PUBLIC على كل دوال المخطط (المنح الصريح لـ anon وauthenticated زي ما هو)
do $public_lock$
declare
  r record;
begin
  for r in
    select p.oid::regprocedure as sig
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
  loop
    execute format('revoke all on function %s from public', r.sig);
  end loop;
end $public_lock$;
`


// نفس قائمة الدوال الداخلية اللي فحص الأمان بيعتبرها ممنوعة على anon.
// بنقراها من نفس الملف عشان تفضل قائمة واحدة، وبنسدّها في آخر الملف الواحد:
// أي دالة داخلية بتتقفل على service_role، حتى لو إنشاءها منح anon صلاحية افتراضية.
const internalSource = fs.readFileSync(path.join(REPO, 'scripts', 'security', 'tests-grants.mjs'), 'utf8')
const internalMatch = internalSource.match(/const INTERNAL_ONLY = \[([\s\S]*?)\]/)
const INTERNAL_ONLY = internalMatch
  ? Array.from(internalMatch[1].matchAll(/'([a-zA-Z0-9_]+)'/g)).map((m) => m[1])
  : []

const internalLock = INTERNAL_ONLY.length
  ? `
${line}
-- قفل الدوال الداخلية على service_role (القائمة نفسها اللي فحص الأمان بيستخدمها)
do $internal_lock$
declare
  r record;
begin
  for r in
    select p.oid::regprocedure as sig
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname = any (array[${INTERNAL_ONLY.map((name) => "'" + name + "'").join(',')}])
  loop
    execute format('revoke all on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
  end loop;
end $internal_lock$;
`
  : ''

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
  parts.push(withOverloadGuards(read(name)))
  parts.push('\n')
})
parts.push(closePublicExecute)
parts.push(internalLock)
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
