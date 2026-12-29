#!/usr/bin/env node
// تشخيص: دخول «كود الفرع» بيعمل جلسة في branch_sessions، والقراءة بتدور عليها في
// dashboard_sessions. السكربت ده بيثبت المشكلة على قاعدة مبنية من ملفات المستودع
// نفسها، وبيطبع مكان التعريفين. تشخيص بس — مش إصلاح.
import { build } from './security/run.mjs'

const db = await build({ setup: true })
await db.exec('set search_path = public, extensions;')

const where = async (fn) => {
  const r = await db.query(`select pg_get_functiondef(p.oid) as d from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname=$1`, [fn])
  const d = r.rows[0]?.d || ''
  const tables = [...d.matchAll(/insert into public\.([a-z_]+)/g)].map(m => m[1])
  const reads = [...d.matchAll(/from public\.([a-z_]+) s\b/g)].map(m => m[1])
  return { fn, writes: [...new Set(tables)], reads: [...new Set(reads)] }
}
console.log('dashboard_login_branch   ', JSON.stringify(await where('dashboard_login_branch')))
console.log('dashboard_session_branch_ids', JSON.stringify(await where('dashboard_session_branch_ids')))

const reg = (await db.query('select public.register_new_restaurant($1,$2,$3,$4,$5,$6) as r', ['مطعم','فرع','TST1','EGP','Africa/Cairo','dev-1'])).rows[0].r
await db.query('select public.set_branch_password($1,$2,$3) as r', [reg.branch_id, reg.ingest_key, 'BranchPass1!'])
const login = (await db.query('select public.dashboard_login_branch($1,$2) as r', [reg.branch_code, 'BranchPass1!'])).rows[0].r
console.log('branch login ok:', login.ok, 'token length:', String(login.token || '').length)
const sessions = (await db.query("select 'branch_sessions' as t, count(*)::int as n from public.branch_sessions union all select 'dashboard_sessions', count(*)::int from public.dashboard_sessions")).rows
console.log('sessions rows:', JSON.stringify(sessions))
try {
  const day = (await db.query('select public.dashboard_day($1,$2::uuid[],$3::date) as r', [login.token, [reg.branch_id], new Date().toISOString().slice(0, 10)])).rows[0].r
  console.log('dashboard_day with that token:', JSON.stringify(day).slice(0, 120))
} catch (error) {
  console.log('dashboard_day with that token: ERROR ->', error.message)
}
