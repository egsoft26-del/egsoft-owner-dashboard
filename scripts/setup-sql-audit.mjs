#!/usr/bin/env node
// npm run test:setup-sql
//
// بيثبت إن الملف الواحد (egsoft-setup.sql) بيعمل نفس القاعدة اللي الملفات المتفرقة بتعملها:
// بيبني قاعدة فاضية من الملف الواحد بس، وبيشغّل عليها كل فحوصات الأمان والصلاحيات
// والـ RPC اللي بتشغّل على الترتيب المتفرق. لو رقم منهم اتغيّر، الملف ناقصه حاجة.
import { build, seed, runAll, results } from './security/run.mjs'
import { makeFixtures } from './security/tests-rpc.mjs'
import './security/tests-schema.mjs'
import './security/tests-tenant.mjs'
import './security/tests-rpc.mjs'
import './security/tests-public.mjs'
import './security/tests-grants.mjs'
import './security/tests-auth.mjs'
import './security/tests-hardening.mjs'

const t0 = Date.now()
console.log('بناء القاعدة من egsoft-setup.sql بس…')
const db = await build({ setup: true })
console.log('زرع بيانات صناعية لمطعمين…')
await seed(db)
await makeFixtures(db)
console.log(`تشغيل ${results.length} فحص…\n`)

const r = await runAll(db)
for (const f of r.failures) console.log('FAIL  ' + f.name + '\n      → ' + f.error)
console.log(`\n${r.pass}/${r.total} فحص ناجح، ${r.fail} فاشل — ${((Date.now() - t0) / 1000).toFixed(1)}s`)
if (r.fail) { console.log('\nالاختبار فشل.'); process.exit(1) }
console.log('كل الفحوصات نجحت.')
