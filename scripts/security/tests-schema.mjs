import { test, assert, eq, asRole, q, one, throws, ANON, claimsFor, IDS } from './run.mjs'

const publicTables = async (db) => (await q(db, `
  select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname='public' and c.relkind='r' order by 1`)).map(r => r.relname)

test('كل جدول في public عليه RLS أو مفيش صلاحية لـ anon', async (db) => {
  const rows = await q(db, `
    select c.relname,
           c.relrowsecurity as rls,
           has_table_privilege('anon', c.oid, 'SELECT') as anon_select,
           has_table_privilege('anon', c.oid, 'INSERT') as anon_insert,
           has_table_privilege('anon', c.oid, 'UPDATE') as anon_update,
           has_table_privilege('anon', c.oid, 'DELETE') as anon_delete,
           has_table_privilege('authenticated', c.oid, 'SELECT') as auth_select
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname='public' and c.relkind='r'`)
  assert(rows.length > 20, 'عدد الجداول قليل — المخطط ما اتحمّلش')
  const bad = rows.filter(r => !r.rls && (r.anon_select || r.anon_insert || r.anon_update || r.anon_delete || r.auth_select))
  eq(bad.map(r => r.relname), [], 'جداول من غير RLS ومفتوحة للأدوار')
})

test('anon ما يقدرش يقرا أي صف من أي جدول', async (db) => {
  const tables = await publicTables(db)
  const leaked = []
  for (const t of tables) {
    const out = await asRole(db, 'anon', async () => {
      try { return Number((await one(db, `select count(*)::int c from public.${t}`)).c) }
      catch { return 0 }
    })
    if (out > 0) leaked.push(`${t}=${out}`)
  }
  eq(leaked, [], 'جداول anon بيقرا منها')
})

test('anon ما يقدرش يكتب في app_settings ولا device_audit', async (db) => {
  for (const t of ['app_settings', 'device_audit']) {
    const err = await asRole(db, 'anon', async () => throws(() => db.query(
      t === 'app_settings'
        ? `insert into public.app_settings (key, value) values ('hacked','1')`
        : `insert into public.device_audit (branch_id, action) values ($1,'forged')`, [IDS.branchA1])))
    assert(err, `${t}: anon قدر يكتب`)
    const col = t === 'app_settings' ? 'value = value' : 'action = action'
    const n = await asRole(db, 'anon', async () => throws(() => db.query(`update public.${t} set ${col}`)))
    assert(n, `${t}: anon قدر يعمل update`)
  }
})

test('anon ما يقدرش يقرا app_settings (public_site_url و enforce_subscription)', async (db) => {
  const v = await asRole(db, 'anon', async () => {
    try { return (await one(db, `select count(*)::int c from public.app_settings`)).c } catch { return 0 }
  })
  eq(Number(v), 0, 'app_settings مقروء لـ anon')
})

test('كل دالة SECURITY DEFINER ليها search_path مثبّت', async (db) => {
  const rows = await q(db, `
    select p.proname, pg_get_function_identity_arguments(p.oid) args, p.proconfig
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname='public' and p.prosecdef`)
  const bad = rows.filter(r => !(r.proconfig || []).some(c => c.startsWith('search_path=')))
  eq(bad.map(r => r.proname + '(' + r.args + ')'), [], 'دوال definer من غير search_path')
})

test('مفيش دالة بتدي EXECUTE لـ PUBLIC', async (db) => {
  const rows = await q(db, `
    select p.proname, pg_get_function_identity_arguments(p.oid) args
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname='public'
      and exists (select 1 from unnest(coalesce(p.proacl, array[]::aclitem[])) a where a::text like '=X/%')
      and p.proname not in ('public_site_base')`)
  eq(rows.map(r => r.proname), [], 'دوال مفتوحة لـ PUBLIC')
})
