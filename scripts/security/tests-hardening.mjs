import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { test, assert, eq, asRole, q, one, throws, claimsFor, IDS } from './run.mjs'
import { F } from './tests-rpc.mjs'
import { SQL_ORDER } from './sql-order.mjs'

const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const rpc = (db, sql, params = []) => one(db, sql, params).then(r => r[Object.keys(r)[0]])

test('ملفات SQL كلها آمنة التكرار: تنفيذها تاني ما بيكسرش حاجة', async (db) => {
  await db.exec('begin')
  try {
    for (const f of SQL_ORDER) {
      await db.exec('set search_path = public, extensions;')
      await db.exec(fs.readFileSync(path.join(REPO, f), 'utf8'))
    }
  } finally { await db.exec('rollback') }
  const n = await one(db, `select count(*)::int c from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public'`)
  assert(Number(n.c) > 100, 'الدوال اختفت بعد التنفيذ التاني')
})

test('anon ما يقدرش يقرا auth.users', async (db) => {
  const n = await asRole(db, 'anon', async () => {
    try { return (await one(db, `select count(*)::int c from auth.users`)).c } catch { return 0 }
  })
  eq(Number(n), 0, 'anon قرا auth.users')
})

test('مفيش مفاتيح سرية في الكود ولا في البناء', async () => {
  const files = []
  const walk = (dir) => {
    if (!fs.existsSync(dir)) return
    for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
      const p = path.join(dir, e.name)
      if (e.isDirectory()) walk(p)
      else if (/\.(ts|tsx|js|mjs|json|html)$/.test(e.name)) files.push(p)
    }
  }
  walk(path.join(REPO, 'src')); walk(path.join(REPO, 'dist'))
  const bad = []
  for (const f of files) {
    const s = fs.readFileSync(f, 'utf8')
    if (/sb_secret_[A-Za-z0-9]/.test(s) || /service_role['"]\s*[,)]/.test(s) || /"role"\s*:\s*"service_role"/.test(s)) bad.push(f)
    if (/eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}/.test(s)) bad.push(f + ' (jwt)')
  }
  eq(bad.map(x => path.relative(REPO, x)), [], 'مفاتيح سرية في الملفات')
})

test('مدة الجلسة 12 ساعة بالكتير', async (db) => {
  const r = await one(db, `select max(expires_at - created_at) d from public.dashboard_sessions`)
  assert(r.d && r.d <= '12:05:00', 'مدة الجلسة: ' + r.d)
})

test('كلمة السر القصيرة بتترفض', async (db) => {
  const err = await throws(() => rpc(db, `select public.set_branch_password($1,'key-a1','1234567') j`, [IDS.branchA1]))
  assert(err && /8/.test(err), 'كلمة سر 7 حروف اتحفظت')
  const c = await rpc(db, `select public.dashboard_change_password($1,'OwnerPass1!','1234567') j`, [F.ownerA])
  eq(c.ok, false, 'تغيير كلمة السر بكلمة قصيرة عدّى')
})

test('نص الشكوى بيتقص عند 1000 حرف', async (db) => {
  await db.query(`delete from public.complaints`)
  const long = 'ا'.repeat(1500)
  const r = await rpc(db, `select public.submit_complaint('ctokA1',4,'other',$1) j`, [long])
  assert(r.ok, 'الشكوى الطويلة اترفضت')
  const row = await one(db, `select char_length(body) n from public.complaints where id=$1`, [r.id])
  eq(Number(row.n), 1000, 'الطول مش متقصوص')
})

test('حقن في توكن الشكوى بيرجع "الرابط مش مظبوط" مش خطأ قاعدة بيانات', async (db) => {
  const r = await asRole(db, 'anon', () => rpc(db, `select public.submit_complaint($1,5,'food','x') j`, [`' or 1=1 --`]))
  eq(r.ok, false, 'حقن في التوكن عدّى')
  eq(r.error, 'الرابط مش مظبوط.', 'رد غريب على توكن فيه حقن')
})

test('ربط فرع بأكواد غلط ما بيغيّرش ملكية', async (db) => {
  const r = await rpc(db, `select public.dashboard_link_branch($1,'SHOPA00001','NOPE') j`, [F.ownerA])
  eq(r.ok, false, 'ربط بكود غلط نجح')
  const owner = await one(db, `select owner_id from public.branches where id=$1`, [IDS.branchB1])
  eq(owner.owner_id, IDS.ownerB, 'ملكية فرع B اتغيّرت')
})

test('جلسة A ما بترجعش بيانات حساب B', async (db) => {
  const info = await rpc(db, `select public.dashboard_session_info($1) j`, [F.ownerA])
  const s = JSON.stringify(info)
  assert(s.includes('ownera'), 'جلسة A مش عارفة نفسها')
  assert(!s.includes('ownerb'), 'جلسة A رجّعت حساب B')
})
