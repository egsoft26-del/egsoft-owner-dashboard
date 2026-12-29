#!/usr/bin/env node
// npm run test:setup-folder
//
// بيثبت إن مجلد setup/ لوحده بيعمل قاعدة شغالة، وإن كل ملفاته آمنة لو اتنفّذت تاني:
//   • بينفّذ الملفات بالترتيب على قاعدة فاضية.
//   • بينفّذها تاني كلها (إعادة التنفيذ لازم تنجح من غير ما تلمس بيانات).
//   • بيزرع بيانات صناعية وبيشغّل كل فحوصات الأمان والصلاحيات والـ RPC.
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { PGlite } from '@electric-sql/pglite'
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto'
import { seed, runAll, results } from './security/run.mjs'
import { makeFixtures } from './security/tests-rpc.mjs'
import './security/tests-schema.mjs'
import './security/tests-tenant.mjs'
import './security/tests-rpc.mjs'
import './security/tests-public.mjs'
import './security/tests-grants.mjs'
import './security/tests-auth.mjs'
import './security/tests-hardening.mjs'

const HERE = path.dirname(fileURLToPath(import.meta.url))
const REPO = path.resolve(HERE, '..')
const SETUP = path.join(REPO, 'setup')

const files = fs.readdirSync(SETUP).filter((name) => /^\d\d-.*\.sql$/.test(name)).sort()
if (!files.length) {
  console.error('مفيش ملفات في setup/ — شغّل npm run build:setup-sql الأول.')
  process.exit(1)
}

const t0 = Date.now()
const db = await PGlite.create({ extensions: { pgcrypto } })
await db.exec('create schema if not exists extensions;')
await db.exec(fs.readFileSync(path.join(HERE, 'security', 'bootstrap.sql'), 'utf8'))

for (const pass of [1, 2]) {
  console.log(`تنفيذ ${files.length} ملف — مرة ${pass}…`)
  for (const name of files) {
    await db.exec('set search_path = public, extensions;')
    try {
      await db.exec(fs.readFileSync(path.join(SETUP, name), 'utf8'))
    } catch (error) {
      console.error(`\nفشل ${name} في مرة ${pass}: ${error.message}`)
      process.exit(1)
    }
  }
}

console.log('زرع بيانات صناعية لمطعمين…')
await seed(db)
await makeFixtures(db)
console.log(`تشغيل ${results.length} فحص…\n`)
const r = await runAll(db)
for (const f of r.failures) console.log('FAIL  ' + f.name + '\n      → ' + f.error)
console.log(`\n${r.pass}/${r.total} فحص ناجح، ${r.fail} فاشل — ${((Date.now() - t0) / 1000).toFixed(1)}s`)
if (r.fail) { console.log('\nالاختبار فشل.'); process.exit(1) }
console.log('كل الفحوصات نجحت.')
