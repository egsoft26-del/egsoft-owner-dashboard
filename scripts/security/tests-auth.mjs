import { test, assert, eq, asRole, q, one, throws, ANON, claimsFor, IDS } from './run.mjs'
import { F } from './tests-rpc.mjs'
import { asRoleCommit } from './run.mjs'

const rpc = (db, sql, params = []) => one(db, sql, params).then(r => r[Object.keys(r)[0]])
const headers = (db, h) => db.query(`select set_config('request.headers', $1, false)`, [JSON.stringify(h)])

test('كلمة السر متخزّنة bcrypt بكلفة 10 على الأقل', async (db) => {
  const h = (await one(db, `select password_hash h from public.owner_accounts where username_key='ownera'`)).h
  const m = /^\$2[aby]\$(\d\d)\$/.exec(h)
  assert(m, 'مش bcrypt')
  assert(Number(m[1]) >= 10, 'كلفة bcrypt ضعيفة: ' + m[1])
  const bh = (await one(db, `select login_password_hash h from public.branches where id=$1`, [IDS.branchA1])).h
  const mb = /^\$2[aby]\$(\d\d)\$/.exec(bh)
  assert(mb && Number(mb[1]) >= 10, 'كلفة bcrypt للفرع ضعيفة')
})

test('تغيير كلمة السر بيعمل hash بكلفة 10', async (db) => {
  const r = await rpc(db, `select public.dashboard_change_password($1,'OwnerPass1!','OwnerPass9!') j`, [F.ownerA])
  assert(r.ok, 'تغيير كلمة السر فشل')
  const h = (await one(db, `select password_hash h from public.owner_accounts where username_key='ownera'`)).h
  const m = /^\$2[aby]\$(\d\d)\$/.exec(h)
  assert(m && Number(m[1]) >= 10, 'الكلفة بعد التغيير: ' + (m && m[1]))
})

test('رسالة الدخول ما بتفرّقش بين حساب موجود وحساب مش موجود', async (db) => {
  const unknown = await asRoleCommit(db, 'anon', async () => {
    await headers(db, { 'cf-connecting-ip': '198.18.0.1' })
    return rpc(db, `select public.dashboard_login_owner('ghost','Whatever1!') j`)
  })
  const nopass = await asRoleCommit(db, 'anon', async () => {
    await headers(db, { 'cf-connecting-ip': '198.18.0.2' })
    return rpc(db, `select public.dashboard_login_owner('nopass','Whatever1!') j`)
  })
  eq(nopass.error, unknown.error, 'الدالة بتفضح وجود الحساب')
})

test('قفل المحاولات بعد 5 غلط من نفس العنوان', async (db) => {
  const ip = '198.18.1.1'
  let last
  await db.query(`delete from public.dashboard_login_attempts`)
  for (let i = 0; i < 6; i++) {
    last = await asRoleCommit(db, 'anon', async () => {
      await headers(db, { 'cf-connecting-ip': ip })
      return rpc(db, `select public.dashboard_login_owner('ownera','wrong-'||$1) j`, [i])
    })
  }
  assert(last.retry_after || /محاولات كتير/.test(last.error || ''), 'مفيش قفل بعد 5 محاولات')
})

test('تزوير X-Forwarded-For ما بيكسرش قفل المحاولات', async (db) => {
  const real = '198.18.2.1'
  await db.query(`delete from public.dashboard_login_attempts`)
  for (let i = 0; i < 5; i++) {
    await asRoleCommit(db, 'anon', async () => {
      await headers(db, { 'x-forwarded-for': '10.0.0.' + i, 'cf-connecting-ip': real })
      return rpc(db, `select public.dashboard_login_owner('ownerb','bad-'||$1) j`, [i])
    })
  }
  const r = await asRoleCommit(db, 'anon', async () => {
    await headers(db, { 'x-forwarded-for': '10.9.9.9', 'cf-connecting-ip': real })
    return rpc(db, `select public.dashboard_login_owner('ownerb','bad-again') j`)
  })
  assert(r.retry_after || /محاولات كتير/.test(r.error || ''), 'تزوير الهيدر كسر القفل')
})

test('owner_reset_request ما بيفرقش بين حساب موجود ومش موجود', async (db) => {
  // من غير جهاز معتمد، الحساب الموجود والمش موجود لازم يردّوا نفس الرد بالحرف.
  await db.query(`update public.branches set approved_machine_id = null`)
  const unknown = await asRoleCommit(db, 'anon', async () => {
    await headers(db, { 'cf-connecting-ip': '198.18.3.1' })
    return rpc(db, `select public.owner_reset_request('nobody@test.local') j`)
  })
  const known = await asRoleCommit(db, 'anon', async () => {
    await headers(db, { 'cf-connecting-ip': '198.18.3.2' })
    return rpc(db, `select public.owner_reset_request('owner-a@test.local') j`)
  })
  eq(unknown.ok, known.ok, 'الرد بيختلف — تسريب وجود الحساب')
  eq(unknown.error || null, known.error || null, 'نص الخطأ بيفضح وجود الحساب')
})

test('تسجيل الخروج بيبطّل التوكن', async (db) => {
  const r = await rpc(db, `select public.dashboard_login_owner('ownera','OwnerPass9!') j`)
  assert(r.ok, 'دخول فشل')
  await rpc(db, `select public.dashboard_logout($1) j`, [r.token])
  const err = await throws(() => rpc(db, `select public.dashboard_branches($1) j`, [r.token]))
  assert(err, 'التوكن لسه شغال بعد الخروج')
})

test('محاولات كتير من نفس الجهاز على حسابات مختلفة بتتحجب', async (db) => {
  const ip = '198.18.7.7'
  await db.query(`delete from public.dashboard_login_attempts`)
  let last
  for (let i = 0; i < 8; i++) {
    last = await asRoleCommit(db, 'anon', async () => {
      await headers(db, { 'cf-connecting-ip': ip })
      return rpc(db, `select public.dashboard_login_owner($1,'Wrong1!') j`, ['ghost' + i])
    })
  }
  assert(last.retry_after || /محاولات كتير/.test(last.error || ''), 'الجهاز فضل يجرّب أسماء مختلفة من غير ما يتحجب')
})

test('كلمة سر طويلة أوي بتترفض قبل حساب الهاش', async (db) => {
  const long = 'x'.repeat(5000)
  const r = await one(db, `select public.dashboard_password_ok($1, (select password_hash from public.owner_accounts where username_key='ownera')) ok`, [long])
  eq(r.ok, false, 'كلمة سر 5000 حرف اتحسبت')
})

test('أقصى 10 جلسات مفتوحة للحساب الواحد', async (db) => {
  await db.query(`insert into public.owner_accounts (username, username_key)
                  values ('trimtest','trimtest') on conflict (username_key) do nothing`)
  const acc = await one(db, `select id from public.owner_accounts where username_key='trimtest'`)
  await db.query(`delete from public.dashboard_sessions where owner_account_id=$1`, [acc.id])
  for (let i = 0; i < 12; i++) {
    await db.query(`insert into public.dashboard_sessions (kind, owner_account_id, token_hash, expires_at)
                    values ('owner', $1, $2, now() + interval '1 hour')`, [acc.id, 'trim-' + i])
  }
  const n = await one(db, `select count(*)::int c from public.dashboard_sessions where owner_account_id=$1 and revoked_at is null`, [acc.id])
  eq(Number(n.c), 10, 'عدد الجلسات المفتوحة: ' + n.c)
})
