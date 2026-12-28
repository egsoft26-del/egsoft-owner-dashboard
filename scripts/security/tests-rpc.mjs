import { test, assert, eq, asRole, q, one, throws, ANON, claimsFor, IDS } from './run.mjs'

const A = claimsFor(IDS.ownerA, 'owner-a@test.local')
export const F = {}

export async function makeFixtures(db) {
  const login = async (u, p) => (await one(db, `select public.dashboard_login_owner($1,$2) j`, [u, p])).j
  const a = await login('ownera', 'OwnerPass1!')
  const b = await login('ownerb', 'OwnerPass2!')
  const br = (await one(db, `select public.dashboard_login_branch('A1','BranchPass1!') j`)).j
  F.ownerA = a.token
  F.ownerB = b.token
  F.branchA1 = br.token
  // جلسة منتهية ومبطّلة، متخزّنة بنفس طريقة الدالة (sha256)
  await db.query(`insert into public.dashboard_sessions (kind, owner_account_id, token_hash, expires_at)
                  select 'owner', id, encode(extensions.digest('expired-token','sha256'),'hex'), now() - interval '1 minute'
                  from public.owner_accounts where username_key='ownera'`)
  await db.query(`insert into public.dashboard_sessions (kind, owner_account_id, token_hash, expires_at, revoked_at)
                  select 'owner', id, encode(extensions.digest('revoked-token','sha256'),'hex'), now() + interval '1 hour', now()
                  from public.owner_accounts where username_key='ownera'`)
  return F
}

const rpc = (db, sql, params = []) => one(db, sql, params).then(r => r[Object.keys(r)[0]])

test('جلسة المالك بتشوف فروع حسابها بس', async (db) => {
  const rows = await rpc(db, `select public.dashboard_branches($1) j`, [F.ownerA])
  const ids = rows.map(r => r.id).sort()
  eq(ids, [IDS.branchA1, IDS.branchA2], 'فروع جلسة A')
})

test('dashboard_day/trend/ops بمعرّف فرع حد تاني بيرجع فاضي', async (db) => {
  const day = await rpc(db, `select public.dashboard_day($1, array[$2]::uuid[], current_date) j`, [F.ownerA, IDS.branchB1])
  eq(day, [], 'dashboard_day سرّب بيانات فرع B')
  const trend = await rpc(db, `select public.dashboard_trend($1, array[$2]::uuid[], current_date-7, current_date) j`, [F.ownerA, IDS.branchB1])
  eq(trend, [], 'dashboard_trend سرّب بيانات فرع B')
  const ops = await rpc(db, `select public.dashboard_ops($1, array[$2]::uuid[], current_date) j`, [F.ownerA, IDS.branchB1])
  eq([(ops.staff||[]).length, (ops.attendance||[]).length], [0, 0], 'dashboard_ops سرّب بيانات فرع B')
})

test('dashboard_remove_branch ما بيشيلش فرع حد تاني', async (db) => {
  const r = await rpc(db, `select public.dashboard_remove_branch($1,$2) j`, [F.ownerA, IDS.branchB1])
  eq(r.ok, false, 'قدر يشيل فرع B')
  eq(await rpc(db, `select count(*)::int c from public.owner_branch_hidden where branch_id=$1`, [IDS.branchB1]), 0)
})

test('جلسة الفرع ما تعملش عمليات مالك', async (db) => {
  const r = await throws(() => rpc(db, `select public.dashboard_remove_branch($1,$2) j`, [F.branchA1, IDS.branchA1]))
  assert(r, 'جلسة فرع شالت فرع')
  const c = await throws(() => rpc(db, `select public.dashboard_change_password($1,'x','NewPass123!') j`, [F.branchA1]))
  assert(c, 'جلسة فرع غيّرت كلمة سر')
  const l = await throws(() => rpc(db, `select public.dashboard_link_branch($1,'SHOPB00001','B1') j`, [F.branchA1]))
  assert(l, 'جلسة فرع ربطت فرع')
})

test('توكن غلط أو منتهي أو مبطّل بيترفض', async (db) => {
  for (const t of ['', 'garbage', 'expired-token', 'revoked-token']) {
    const err = await throws(() => rpc(db, `select public.dashboard_branches($1) j`, [t]))
    assert(err && /الجلسة/.test(err), 'توكن "' + t + '" عدّى')
  }
})

test('التوكن مش متخزّن خام في القاعدة', async (db) => {
  const n = await rpc(db, `select count(*)::int c from public.dashboard_sessions where token_hash=$1 or token_hash=$2`, [F.ownerA, F.branchA1])
  eq(n, 0, 'التوكن متخزّن خام')
  const h = await rpc(db, `select count(*)::int c from public.dashboard_sessions where token_hash = encode(extensions.digest($1,'sha256'),'hex')`, [F.ownerA])
  eq(h, 1, 'التوكن مش متخزّن كـ hash')
})

test('جلسة الفرع بتقرا بيانات فرعها بس', async (db) => {
  const d = await rpc(db, `select public.branch_session_data($1) j`, [F.branchA1])
  assert(d && d.branch && d.branch.id === IDS.branchA1, 'جلسة الفرع رجّعت فرع تاني')
  const err = await throws(() => rpc(db, `select public.branch_session_data($1) j`, [F.ownerA]))
  assert(err, 'توكن مالك اشتغل كجلسة فرع')
})

test('owner_complaints بترجّع شكاوى فروعي بس', async (db) => {
  const r = await asRole(db, 'authenticated', () => rpc(db, `select public.owner_complaints(100) j`), A)
  assert(r.ok, 'owner_complaints فشلت')
  assert(r.rows.every(x => x.branch_id !== IDS.branchB1), 'شكاوى فرع B ظاهرة')
  const read = await asRole(db, 'authenticated', () => rpc(db, `select public.owner_complaint_read((select id from public.complaints where branch_id=$1)) j`, [IDS.branchB1]), A)
  eq(read.ok, false, 'A علّم شكوى B كمقروءة')
})

test('owner_complaints بترفض anon', async (db) => {
  const r = await asRole(db, 'anon', () => rpc(db, `select public.owner_complaints(100) j`))
  eq(r.ok, false, 'anon قرا شكاوى')
})

test('ingest بمفتاح فرع تاني بيترفض', async (db) => {
  const err = await throws(() => rpc(db, `select public.ingest_hourly_summary($1,'key-a1',date_trunc('hour',now()),'{}'::jsonb) j`, [IDS.branchB1]))
  assert(err && /مفتاح/.test(err), 'رفع بفرع B بمفتاح A عدّى')
  const ok = await rpc(db, `select public.ingest_hourly_summary($1,'key-a1',date_trunc('hour',now()) + interval '1 hour','{"currency":"EGP"}'::jsonb) j`, [IDS.branchA1])
  assert(ok && (ok.ok !== false), 'الرفع بمفتاحه الصح فشل')
})

test('claim_sync_request بمفتاح غلط بيترفض', async (db) => {
  const err = await throws(() => rpc(db, `select public.claim_sync_request($1,'wrong-key') j`, [IDS.branchA1]))
  assert(err, 'claim بمفتاح غلط عدّى')
})
