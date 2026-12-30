import { build } from './scripts/security/run.mjs'
const db = await build({ setup: true })
const r = await db.query(`
  select p.oid::regprocedure::text as sig,
         has_function_privilege('anon', p.oid, 'execute') as anon_exec,
         p.proacl::text as acl
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname in ('dashboard_password_ok','dashboard_note_failure')`)
console.log(r.rows)
process.exit(0)
