import { test, assert, eq, asRole, q, one, throws, ANON, claimsFor, IDS } from './run.mjs'

const A = claimsFor(IDS.ownerA, 'owner-a@test.local')
const B = claimsFor(IDS.ownerB, 'owner-b@test.local')

test('authenticated (A) بيشوف فروعه ومتاجره بس', async (db) => {
  const r = await asRole(db, 'authenticated', async () => ({
    shops: (await q(db, `select id from public.shops`)).map(x => x.id),
    branches: (await q(db, `select id from public.branches order by id`)).map(x => x.id),
    summaries: (await q(db, `select distinct branch_id from public.hourly_summaries`)).map(x => x.branch_id),
    staff: (await q(db, `select distinct branch_id from public.staff`)).map(x => x.branch_id),
    complaints: (await q(db, `select distinct branch_id from public.complaints`)).map(x => x.branch_id)
  }), A)
  eq(r.shops, [IDS.shopA], 'متاجر A')
  eq(r.branches, [IDS.branchA1, IDS.branchA2], 'فروع A')
  assert(!r.summaries.includes(IDS.branchB1), 'ملخصات فرع B ظاهرة لـ A')
  assert(!r.staff.includes(IDS.branchB1), 'موظفين فرع B ظاهرين لـ A')
  assert(!r.complaints.includes(IDS.branchB1), 'شكاوى فرع B ظاهرة لـ A')
})

test('authenticated (B) ما بيشوفش حاجة من A', async (db) => {
  const r = await asRole(db, 'authenticated', async () => ({
    shops: (await q(db, `select id from public.shops`)).map(x => x.id),
    branches: (await q(db, `select id from public.branches`)).map(x => x.id),
    complaints: (await q(db, `select distinct branch_id from public.complaints`)).map(x => x.branch_id)
  }), B)
  eq(r.shops, [IDS.shopB], 'متاجر B')
  eq(r.branches, [IDS.branchB1], 'فروع B')
  eq(r.complaints, [IDS.branchB1], 'شكاوى B')
})

test('authenticated ما يقدرش يكتب في الجداول اللي الموقع بيكتبها بدوال بس', async (db) => {
  for (const sql of [
    `insert into public.hourly_summaries (shop_id, branch_id, bucket_hour, business_date, sales_total) values ($1,$2,now(),current_date,999999)`,
    `insert into public.complaints (shop_id, branch_id, rating, body) values ($1,$2,5,'مزيفة')`,
    `update public.branches set ingest_key='stolen' where id=$3`,
    `insert into public.dashboard_sessions (kind, owner_account_id, token_hash, expires_at) values ('owner',$4,'x',now()+interval '1 day')`
  ]) {
    const params = sql.includes('$4') ? [null] : [IDS.shopA, IDS.branchA1, IDS.branchB1]
    const err = await asRole(db, 'authenticated', async () => throws(() => db.query(sql, sql.includes('$4') ? [IDS.ownerA] : params)), A)
    assert(err, 'authenticated قدر يكتب: ' + sql.slice(0, 40))
  }
})

test('owner_profiles: كل واحد بيقرا ويكتب ملفه بس', async (db) => {
  const r = await asRole(db, 'authenticated', async () => {
    await db.query(`insert into public.owner_profiles (user_id, full_name) values ($1,'أ')`, [IDS.ownerA])
    return (await q(db, `select user_id from public.owner_profiles`)).map(x => x.user_id)
  }, A)
  eq(r, [IDS.ownerA], 'بروفايل حد تاني')
})
