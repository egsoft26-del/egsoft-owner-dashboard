import { test, assert, eq, asRole, q, one, throws, ANON, claimsFor, IDS } from './run.mjs'
import { F } from './tests-rpc.mjs'
import { asRoleCommit } from './run.mjs'

const rpc = (db, sql, params = []) => one(db, sql, params).then(r => r[Object.keys(r)[0]])
const headers = (db, h) => db.query(`select set_config('request.headers', $1, false)`, [JSON.stringify(h)])

test('submit_complaint: توكن غلط بيترفض', async (db) => {
  const r = await asRole(db, 'anon', () => rpc(db, `select public.submit_complaint('nope',5,'food','x') j`))
  eq(r.ok, false, 'شكوى بتوكن غلط عدّت')
})

test('submit_complaint: بيقبل شكوى وanon ما يقدرش يقراها', async (db) => {
  const r = await asRole(db, 'anon', () => rpc(db, `select public.submit_complaint('ctokA1',4,'service','تجربة') j`))
  assert(r.ok, 'الشكوى ما اتقبلتش')
  const n = await asRole(db, 'anon', async () => {
    try { return (await one(db, `select count(*)::int c from public.complaints`)).c } catch { return 0 }
  })
  eq(Number(n), 0, 'anon قرا الشكاوى')
})

test('submit_complaint: نص فيه SQL أو HTML بيتخزن زي ما هو ومابيكسرش حاجة', async (db) => {
  const payload = `'); drop table public.complaints; --<img src=x onerror=alert(1)>`
  await db.query(`delete from public.complaints`)
  const r = await asRoleCommit(db, 'anon', () => rpc(db, `select public.submit_complaint('ctokA1',3,'other',$1) j`, [payload]))
  assert(r.ok, 'الشكوى اترفضت')
  const row = await one(db, `select body from public.complaints where id=$1`, [r.id])
  eq(row.body, payload, 'النص اتغيّر — احتمال حقن')
  const still = await one(db, `select count(*)::int c from public.complaints`)
  assert(Number(still.c) >= 1, 'جدول الشكاوى اتأثر')
})

test('submit_complaint: حد أقصى 10 شكاوى لكل فرع في 10 دقايق', async (db) => {
  await db.query(`delete from public.complaints`)
  await db.query(`insert into public.complaints (shop_id, branch_id, rating, body)
                  select $1,$2,5,'سبام '||g from generate_series(1,10) g`, [IDS.shopA, IDS.branchA2])
  const r = await asRoleCommit(db, 'anon', () => rpc(db, `select public.submit_complaint('ctokA2',5,'food','كمان') j`))
  eq(r.ok, false, 'الحد لكل فرع مش شغال')
})

test('submit_complaint: حد لكل IP على مستوى كل الفروع', async (db) => {
  // 10 شكاوى من نفس العنوان على فروع مختلفة مسموحة، واللي بعدهم بيترفض
  const ip = '203.0.113.7'
  await db.query(`delete from public.complaints`)
  await db.query(`delete from public.public_requests`)
  const out = []
  for (let i = 0; i < 11; i++) {
    await db.query(`delete from public.complaints`)
    const r = await asRoleCommit(db, 'anon', async () => {
      await headers(db, { 'cf-connecting-ip': ip })
      return rpc(db, `select public.submit_complaint($1,5,'food',$2) j`, [i % 2 ? 'ctokA1' : 'ctokA2', 'سبام ' + i])
    })
    out.push(r.ok)
  }
  assert(out.slice(0, 10).every(Boolean), 'الحد لكل IP اشتغل بدري')
  eq(out[10], false, 'مفيش حد لكل IP — سبام من عنوان واحد عدّى')
})

test('request_ip بيعتمد على عنوان السيرفر مش على X-Forwarded-For المزوّر', async (db) => {
  const r1 = await asRole(db, null, async () => {
    await headers(db, { 'x-forwarded-for': '1.2.3.4, 198.51.100.9' })
    return (await one(db, `select public.request_ip() ip`)).ip
  })
  eq(r1, '198.51.100.9', 'request_ip بياخد أول قيمة (قابلة للتزوير)')
  const r2 = await asRole(db, null, async () => {
    await headers(db, { 'x-forwarded-for': '1.2.3.4', 'cf-connecting-ip': '198.51.100.9' })
    return (await one(db, `select public.request_ip() ip`)).ip
  })
  eq(r2, '198.51.100.9', 'cf-connecting-ip مش مستخدم')
  const r3 = await asRole(db, null, async () => {
    await headers(db, { 'x-forwarded-for': '1.2.3.4', 'cf-connecting-ip': '198.51.100.9' })
    return (await one(db, `select public.dashboard_ip_key() = encode(extensions.digest('198.51.100.9','sha256'),'hex') same`)).same
  })
  eq(r3, true, 'dashboard_ip_key بيتأثر بالعنوان المزوّر')
})

test('public_menu بيرجّع المنيو المنشور بس', async (db) => {
  const ok = await asRole(db, 'anon', () => rpc(db, `select public.public_menu('menua1') j`))
  assert(ok && ok.ok !== false, 'المنيو المنشور ما رجعش')
  const bad = await asRole(db, 'anon', () => rpc(db, `select public.public_menu('nope') j`))
  eq(bad.ok, false, 'منيو بكود غلط رجع')
})

test('public_complaint_shop ما بيديش أي بيانات غير اسم المكان', async (db) => {
  const r = await asRole(db, 'anon', () => rpc(db, `select public.public_complaint_shop('ctokB1') j`))
  eq(Object.keys(r).sort(), ['branch_name', 'ok', 'shop_name'], 'الدالة بترجّع حقول زيادة')
})

test('public_home بيرجّع رابط الدليفري بس، من غير أي حاجة عن الطاولات', async (db) => {
  // الإعدادات فاضية، والفرع المنشور واحد بس: هو اللي بيستقبل الدليفري
  const r = await asRole(db, 'anon', () => rpc(db, `select public.public_home() j`))
  eq(r.ok, true, 'الفرع المنشور الوحيد ما اتعرّفش')
  eq(Object.keys(r).sort(), ['branch_name', 'delivery_url', 'menu_slug', 'menu_url', 'ok', 'shop_name'], 'الدالة بترجّع حقول زيادة')
  eq(r.menu_slug, 'menua1', 'الرابط مش على الفرع المنشور')
  assert(String(r.delivery_url).endsWith('/order/menua1'), 'رابط الدليفري مش على /order/<slug>')
  assert(!JSON.stringify(r).includes('tabletok'), 'الرابط فيه توكن طاولة')
})

test('public_home بيحترم الفرع اللي في الإعدادات', async (db) => {
  await db.exec(`update public.app_settings set value = 'menua1' where key = 'public_shop_slug'`)
  const r = await asRole(db, 'anon', () => rpc(db, `select public.public_home() j`))
  eq(r.menu_slug, 'menua1', 'الإعدادات اتجاهلت')
  await db.exec(`update public.app_settings set value = '' where key = 'public_shop_slug'`)
})

test('dashboard_public_links بيرفض من غير جلسة', async (db) => {
  const err = await asRole(db, 'anon', () => throws(() => db.query(`select public.dashboard_public_links('nope')`)))
  assert(err, 'دالة اللوحة اشتغلت من غير جلسة')
})
