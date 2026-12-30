// أول أوردر كامل على قاعدة مبنية من الملف الواحد بس (egsoft-setup.sql):
// التطبيق بيسجل المطعم والفرع، بيرفع المنيو، عميل بيطلب من المنيو، والتطبيق بيرفع
// ملخص ساعة فيه البيعة، واللوحة بتقرا البيعة بدوال الجلسة. كله بدور anon زي
// PostgREST بالظبط، ومفيش أي مشروع Supabase حقيقي هنا.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { build } from './security/run.mjs'

const anon = async (db, sql, params = []) => {
  await db.exec("set search_path = public, extensions; select set_config('request.jwt.claims', '{\"role\":\"anon\"}', true);")
  const result = await db.query(sql, params)
  return result.rows
}

test('من مشروع فاضي: تسجيل مطعم، منيو، أوردر عميل، ورفع البيعة للوحة', async () => {
  const db = await build({ setup: true })

  // 1) التطبيق: أول مطعم على المشروع الجديد
  const [registered] = await anon(db, 'select public.register_new_restaurant($1,$2,$3,$4,$5,$6) as r', [
    'مطعم الاختبار', 'الفرع الأول', 'TST1', 'EGP', 'Africa/Cairo', 'device-ref-1'
  ])
  const reg = registered.r
  assert.equal(reg.ok, true, 'التسجيل رفض: ' + JSON.stringify(reg))
  assert.ok(reg.shop_code, 'مفيش كود محل')
  assert.ok(reg.branch_id && reg.ingest_key, 'مفيش رقم فرع أو مفتاح رفع')
  const branchId = reg.branch_id
  const ingestKey = reg.ingest_key
  const machineId = 'machine-1'

  // 2) التطبيق: رفع المنيو
  const menu = {
    currency: 'EGP',
    updated_at: new Date().toISOString(),
    categories: [{
      id: 'cat-1', name: 'مشروبات', description: '', sort: 1,
      items: [{
        id: 'item-1', name: 'شاي', description: '', price: 25, available: true, sort: 1,
        service_rate: 0, tax_rate: 0, delivery_service_rate: 0, delivery_tax_rate: 0,
        takeaway_service_rate: 0, takeaway_tax_rate: 0, variants: []
      }]
    }]
  }
  const [pushed] = await anon(db, 'select public.push_menu($1,$2,$3::jsonb,$4) as r', [branchId, ingestKey, JSON.stringify(menu), machineId])
  assert.equal(pushed.r.ok, true, 'رفع المنيو رفض: ' + JSON.stringify(pushed.r))

  // 3) الموقع: المنيو العام بيقرا الصنف
  const slug = reg.menu_slug
  assert.ok(slug, 'مفيش عنوان منيو')
  const [publicMenu] = await anon(db, 'select public.public_menu($1) as m', [slug])
  assert.equal(publicMenu.m.ok, true, 'المنيو العام مش راد: ' + JSON.stringify(publicMenu.m))
  const itemNames = JSON.stringify(publicMenu.m)
  assert.match(itemNames, /شاي/, 'الصنف مش ظاهر في المنيو العام')

  // 4) عميل: أول أوردر دليفري من صفحة المنيو
  const [order] = await anon(db, 'select public.submit_menu_order($1,$2::jsonb,$3,$4,$5,$6,$7,$8) as o', [
    slug,
    JSON.stringify([{ item_id: 'item-1', variant_id: null, qty: 2, note: null }]),
    'delivery', 'عميل الاختبار', '01000000000', 'شارع الاختبار', '', 50
  ])
  assert.equal(order.o.ok, true, 'الأوردر اترفض: ' + JSON.stringify(order.o))
  const orderId = order.o.order_id || order.o.id
  assert.ok(orderId, 'مفيش رقم أوردر')

  // 5) التطبيق: رفع ملخص الساعة اللي فيه البيعة
  const payload = {
    currency: 'EGP',
    business_date: new Date().toISOString().slice(0, 10),
    owner_username: '',
    owner_new_account: false,
    sales_total: 50,
    billed_total: 50,
    collected_total: 50,
    delivery_commissions_total: 0,
    orders_count: 1,
    payments: { cash: 50, card: 0, wallet: 0 },
    top_items: [{ product_id: 'item-1', name: 'شاي', category: 'مشروبات', quantity: 2, revenue: 50 }],
    expenses: [],
    expenses_total: 0,
    returns_count: 0,
    returns_amount: 0,
    returns: [],
    cancelled_orders: 0,
    cancelled_amount: 0,
    open_tables: 0,
    running_delivery: 1
  }
  const bucket = new Date()
  bucket.setMinutes(0, 0, 0)
  const [ingested] = await anon(db, 'select public.ingest_hourly_summary($1,$2,$3::timestamptz,$4::jsonb,$5) as r', [
    branchId, ingestKey, bucket.toISOString(), JSON.stringify(payload), machineId
  ])
  assert.equal(ingested.r.ok, true, 'رفع الساعة اترفض: ' + JSON.stringify(ingested.r))

  // 6) اللوحة: حساب مالك على المتجر بيدخل ويقرا اليوم
  await db.exec("set search_path = public, extensions;")
  await db.query("insert into auth.users (id, email) values ($1,$2) on conflict do nothing", ['33333333-3333-3333-3333-333333333333', 'owner-test@test.local'])
  await db.query("insert into public.owner_accounts (username, username_key, password_hash, shop_id, user_id) values ($1,$2,extensions.crypt($3, extensions.gen_salt('bf',10)),$4,$5) on conflict do nothing", ['ownertest','ownertest','OwnerPass1!', reg.shop_id, '33333333-3333-3333-3333-333333333333'])
  const [login] = await anon(db, 'select public.dashboard_login_owner($1,$2) as r', ['ownertest', 'OwnerPass1!'])
  assert.equal(login.r.ok, true, 'دخول المالك رفض: ' + JSON.stringify(login.r))
  const token = login.r.token
  assert.ok(token, 'مفيش توكن جلسة')

  const [day] = await anon(db, 'select public.dashboard_day($1,$2::uuid[],$3::date) as r', [token, [branchId], payload.business_date])
  const rows = Array.isArray(day.r) ? day.r : (day.r?.rows || [])
  assert.ok(rows.length >= 1, 'اليوم مش راد صفوف: ' + JSON.stringify(day.r))
  const total = Number(rows[0].sales_total ?? rows[0].salesTotal ?? 0)
  assert.equal(total, 50, 'المبيعات اللي وصلت اللوحة مش 50: ' + JSON.stringify(rows[0]))
})

// المشتريات على مشروع مبني من الملف الواحد: الفرع بيرفع مشتريات اليوم،
// واللوحة بتقراها من purchases_daily (خامات / غير خامات / الإجمالي).
test('من مشروع فاضي: رفع المشتريات وقراءتها من اللوحة', async () => {
  const db = await build({ setup: true })

  const [registered] = await anon(db, 'select public.register_new_restaurant($1,$2,$3,$4,$5,$6) as r', [
    'مطعم المشتريات', 'الفرع الأول', 'PUR1', 'EGP', 'Africa/Cairo', 'device-ref-2'
  ])
  const reg = registered.r
  assert.equal(reg.ok, true, 'التسجيل رفض: ' + JSON.stringify(reg))
  const branchId = reg.branch_id
  const ingestKey = reg.ingest_key
  const machineId = 'machine-p1'
  const today = new Date().toISOString().slice(0, 10)

  const rows = [
    { source_id: 'po-1:line-1', business_date: today, purchase_date: today, kind: 'raw', item_name: 'لحمة', unit: 'كيلو', quantity: 2, unit_price: 150, total: 300, supplier: 'محل الألبان', notes: null },
    { source_id: 'po-2', business_date: today, purchase_date: today, kind: 'other', item_name: 'كهرباء', unit: '', quantity: 1, unit_price: 450, total: 450, supplier: null, notes: null }
  ]
  const [pushed] = await anon(db, 'select public.push_purchases($1,$2,$3::jsonb,$4,$5,$6::date) as r', [
    branchId, ingestKey, JSON.stringify(rows), machineId, false, today
  ])
  assert.equal(pushed.r.ok, true, 'رفع المشتريات اترفض: ' + JSON.stringify(pushed.r))

  // الرفع تاني بنفس المصدر بيعمل تحديث مش تكرار.
  await anon(db, 'select public.push_purchases($1,$2,$3::jsonb,$4,$5,$6::date) as r', [
    branchId, ingestKey, JSON.stringify(rows), machineId, false, today
  ])
  const [counts] = await anon(db, 'select count(*)::int as n, sum(total)::numeric as total from public.purchases where branch_id = $1', [branchId])
  assert.equal(Number(counts.n), 2, 'المشتريات اتكررت: ' + JSON.stringify(counts))
  assert.equal(Number(counts.total), 750, 'إجمالي المشتريات غلط: ' + JSON.stringify(counts))

  const [daily] = await anon(db, 'select raw_total, other_total, total from public.purchases_daily where branch_id = $1 and business_date = $2::date', [branchId, today])
  assert.ok(daily, 'view المشتريات مش راجعة صف')
  assert.equal(Number(daily.raw_total), 300, 'خامات غلط: ' + JSON.stringify(daily))
  assert.equal(Number(daily.other_total), 450, 'غير خامات غلط: ' + JSON.stringify(daily))
  assert.equal(Number(daily.total), 750, 'الإجمالي غلط: ' + JSON.stringify(daily))

  // مفتاح فرع غلط بيترفض.
  let refused = false
  try {
    await anon(db, 'select public.push_purchases($1,$2,$3::jsonb,$4,$5,$6::date) as r', [branchId, 'wrong-key', JSON.stringify(rows), machineId, false, today])
  } catch { refused = true }
  assert.equal(refused, true, 'رفع بمفتاح غلط عدّى')
})

// الملف آمن لو اتنفّذ مرتين: نفس المشروع، نفس النتيجة، ومفيش خطأ.
test('الملف الواحد بيتنفّذ مرتين على نفس المشروع من غير أخطاء', async () => {
  const fs = await import('node:fs')
  const path = await import('node:path')
  const { fileURLToPath } = await import('node:url')
  const here = path.dirname(fileURLToPath(import.meta.url))
  const single = path.join(here, '..', 'egsoft-setup.sql')
  const db = await build({ setup: true })
  await db.exec('set search_path = public, extensions;')
  await db.exec(fs.readFileSync(single, 'utf8'))
  const tables = (await db.query("select count(*)::int as n from information_schema.tables where table_schema = 'public'")).rows[0]
  assert.ok(Number(tables.n) > 20, 'الجداول مش موجودة بعد التنفيذ التاني: ' + JSON.stringify(tables))
  const funcs = (await db.query("select count(*)::int as n from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public'")).rows[0]
  assert.ok(Number(funcs.n) > 40, 'الدوال مش موجودة بعد التنفيذ التاني: ' + JSON.stringify(funcs))
})

// المشكلة اللي صاحب المحل شافها: المشروع فيه نسخة قديمة من push_purchases بمعاملات أقل،
// فبقى فيه overload والنداء بيرجع PGRST202. الملف الواحد لازم يمسح النسخة القديمة.
test('الملف الواحد بيمسح النسخة القديمة من الدالة بدل ما يعمل overload', async () => {
  const fs = await import('node:fs')
  const path = await import('node:path')
  const { fileURLToPath } = await import('node:url')
  const here = path.dirname(fileURLToPath(import.meta.url))
  const single = path.join(here, '..', 'egsoft-setup.sql')
  const db = await build({ setup: true })

  // نسخة قديمة بنفس الاسم ومعاملات أقل، زي اللي كانت في مشروعه.
  await db.exec(`create or replace function public.push_purchases(p_branch_id uuid, p_ingest_key text, p_rows jsonb, p_machine_id text, p_replace_date boolean)
    returns jsonb language sql as $$ select '{"ok":true,"old":true}'::jsonb $$;`)
  const before = (await db.query("select count(*)::int as n from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='push_purchases'")).rows[0]
  assert.equal(Number(before.n), 2, 'المشروع مبقاش فيه نسختين قبل الاختبار: ' + JSON.stringify(before))

  await db.exec('set search_path = public, extensions;')
  await db.exec(fs.readFileSync(single, 'utf8'))

  const after = (await db.query("select count(*)::int as n, min(p.pronargs)::int as minargs, max(p.pronargs)::int as maxargs from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='push_purchases'")).rows[0]
  assert.equal(Number(after.n), 1, 'لسه فيه أكتر من نسخة: ' + JSON.stringify(after))
  assert.equal(Number(after.minargs), 6, 'النسخة الباقية مش بالستة معاملات: ' + JSON.stringify(after))
})

// المشتريات لازم توصل للوحة المالك عن طريق دوال الجلسة (dashboard_day)،
// مش عن طريق قراءة الجداول مباشرة - ده اللي كان ناقص.
test('dashboard_day بيرجّع مشتريات اليوم لصاحب المالك', async () => {
  const db = await build({ setup: true })
  const [registered] = await anon(db, 'select public.register_new_restaurant($1,$2,$3,$4,$5,$6) as r', [
    'مطعم اللوحة', 'الفرع الأول', 'DASH1', 'EGP', 'Africa/Cairo', 'device-ref-3'
  ])
  const reg = registered.r
  assert.equal(reg.ok, true, 'التسجيل رفض: ' + JSON.stringify(reg))
  const branchId = reg.branch_id
  const today = new Date().toISOString().slice(0, 10)

  const rows = [
    { source_id: 'p1', business_date: today, purchase_date: today, kind: 'raw', item_name: 'لحمة', unit: 'كيلو', quantity: 2, unit_price: 150, total: 300, paid_from_drawer: true },
    { source_id: 'p2', business_date: today, purchase_date: today, kind: 'other', item_name: 'كهرباء', unit: '', quantity: 1, unit_price: 450, total: 450, paid_from_drawer: false }
  ]
  await anon(db, 'select public.push_purchases($1,$2,$3::jsonb,$4,$5,$6::date) as r', [branchId, reg.ingest_key, JSON.stringify(rows), 'machine-d1', false, today])

  // صف ساعة عشان dashboard_day يرجّع صف للفرع
  const payload = {
    business_date: today, sales_total: 100, orders_count: 1, collected_total: 100,
    payments: { cash: 100, card: 0, wallet: 0 }, items: [], expenses: [], expenseTotal: 0,
    returns: [], cancelled_orders: 0, cancelled_amount: 0, open_tables: 0, running_delivery: 0
  }
  const bucket = new Date(); bucket.setMinutes(0, 0, 0)
  await anon(db, 'select public.ingest_hourly_summary($1,$2,$3::timestamptz,$4::jsonb,$5) as r', [branchId, reg.ingest_key, bucket.toISOString(), JSON.stringify(payload), 'machine-d1'])

  await db.exec('set search_path = public, extensions;')
  await db.query("insert into auth.users (id, email) values ($1,$2) on conflict do nothing", ['44444444-4444-4444-4444-444444444444', 'owner-dash@test.local'])
  await db.query("insert into public.owner_accounts (username, username_key, password_hash, shop_id, user_id) values ($1,$2,extensions.crypt($3, extensions.gen_salt('bf', 10)),(select shop_id from public.branches where id = $4),$5) on conflict do nothing", ['ownerdash', 'ownerdash', 'OwnerPass1!', branchId, '44444444-4444-4444-4444-444444444444'])
  const [login] = await anon(db, 'select public.dashboard_login_owner($1,$2) as r', ['ownerdash', 'OwnerPass1!'])
  assert.equal(login.r.ok, true, 'دخول المالك رفض: ' + JSON.stringify(login.r))

  const [day] = await anon(db, 'select public.dashboard_day($1,$2::uuid[],$3::date) as r', [login.r.token, [branchId], today])
  const dayRows = Array.isArray(day.r) ? day.r : (day.r?.rows || [])
  assert.ok(dayRows.length >= 1, 'dashboard_day مش راجع صفوف: ' + JSON.stringify(day.r))
  const withPurchases = dayRows.find((row) => row.purchases_total !== null && row.purchases_total !== undefined)
  assert.ok(withPurchases, 'مفيش مشتريات في رد dashboard_day: ' + JSON.stringify(dayRows[0]).slice(0, 300))
  assert.equal(Number(withPurchases.purchases_raw), 300, 'خامات غلط: ' + JSON.stringify(withPurchases))
  assert.equal(Number(withPurchases.purchases_other), 450, 'غير خامات غلط: ' + JSON.stringify(withPurchases))
  assert.equal(Number(withPurchases.purchases_total), 750, 'الإجمالي غلط: ' + JSON.stringify(withPurchases))
  assert.equal(withPurchases.purchases_cash, undefined, 'المدفوع من الدرج لسه بيتبعت: ' + JSON.stringify(withPurchases))
})
