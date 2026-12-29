// اختبار أمني كامل لقاعدة البيانات: بيبني نسخة محلية من نفس ملفات SQL بالترتيب،
// بيزرع مطعمين صناعيين، وبعدين بينفّذ كل الفحوصات بدور anon و authenticated
// زي ما PostgREST بيعمل بالظبط. مفيش أي اتصال بمشروع Supabase الحقيقي.
import { PGlite } from '@electric-sql/pglite'
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { SQL_ORDER } from './sql-order.mjs'

const HERE = path.dirname(fileURLToPath(import.meta.url))
const REPO = path.resolve(HERE, '../..')
const read = (p) => fs.readFileSync(p, 'utf8')

export async function build({ verbose = false, setup = false } = {}) {
  const db = await PGlite.create({ extensions: { pgcrypto } })
  await db.exec('create schema if not exists extensions;')
  await db.exec(read(path.join(HERE, 'bootstrap.sql')))
  // setup=true بيبني من ملف واحد (egsoft-setup.sql) بدل الملفات المتفرقة: نفس القاعدة،
  // بس من المسار اللي بيتلصق فعلًا في مشروع Supabase جديد.
  if (setup) {
    const single = path.join(REPO, 'egsoft-setup.sql')
    if (!fs.existsSync(single)) throw new Error('مفيش egsoft-setup.sql — شغّل npm run build:setup-sql الأول.')
    await db.exec('set search_path = public, extensions;')
    try { await db.exec(read(single)) } catch (e) { throw new Error('egsoft-setup.sql: ' + e.message) }
    return db
  }
  for (const f of SQL_ORDER) {
    const full = path.join(REPO, f)
    if (!fs.existsSync(full)) throw new Error('ملف SQL مش موجود: ' + f)
    await db.exec('set search_path = public, extensions;')
    try { await db.exec(read(full)) } catch (e) { throw new Error(f + ': ' + e.message) }
    if (verbose) console.log('  loaded', f)
  }
  return db
}

export async function seed(db) {
  await db.exec('set search_path = public, extensions;')
  await db.exec(read(path.join(HERE, 'seed.sql')))
}

export const IDS = {
  ownerA: '11111111-1111-1111-1111-111111111111',
  ownerB: '22222222-2222-2222-2222-222222222222',
  shopA: 'aaaaaaaa-0000-0000-0000-000000000001',
  shopB: 'bbbbbbbb-0000-0000-0000-000000000001',
  branchA1: 'b0000000-0000-0000-0000-00000000000a',
  branchA2: 'b0000000-0000-0000-0000-00000000000b',
  branchB1: 'b0000000-0000-0000-0000-00000000000c'
}

export const results = []
let current = null
export function test(name, fn) { results.push({ name, fn }) }

export async function runAll(db) {
  let pass = 0
  const failures = []
  for (const t of results) {
    current = t
    try { await t.fn(db); pass++ }
    catch (e) { failures.push({ name: t.name, error: e.message }) }
  }
  return { pass, fail: failures.length, failures, total: results.length }
}

export function assert(cond, msg) { if (!cond) throw new Error(msg || 'assertion failed') }
export function eq(a, b, msg) {
  const A = JSON.stringify(a), B = JSON.stringify(b)
  if (A !== B) throw new Error(`${msg || 'not equal'}: got ${A}, want ${B}`)
}

// ينفّذ كود بدور معيّن وبـ JWT claims، وبيرجّع الدنيا زي ما كانت (rollback دايمًا).
export async function asRole(db, role, fn, claims = null) {
  await db.exec('begin')
  try {
    if (role) await db.exec(`set local role ${role}`)
    if (claims) await db.query(`select set_config('request.jwt.claims', $1, true)`, [JSON.stringify(claims)])
    return await fn()
  } finally {
    await db.exec('rollback').catch(() => {})
    await db.exec('reset role').catch(() => {})
  }
}

// نسخة بتعمل commit: للحاجات اللي بتعدّ المحاولات (rate limit) وبتختبر التراكم.
export async function asRoleCommit(db, role, fn, claims = null) {
  try {
    if (role) await db.exec(`set role ${role}`)
    if (claims) await db.query(`select set_config('request.jwt.claims', $1, false)`, [JSON.stringify(claims)])
    return await fn()
  } finally {
    await db.exec('reset role').catch(() => {})
    await db.query(`select set_config('request.jwt.claims', '', false)`).catch(() => {})
  }
}

export const ANON = ['anon', null]
export const claimsFor = (uid, email, role = 'authenticated') => ({ sub: uid, role, email })

export async function q(db, sql, params = []) { return (await db.query(sql, params)).rows }
export async function one(db, sql, params = []) { return (await q(db, sql, params))[0] }
export async function throws(fn) {
  try { await fn(); return null } catch (e) { return e.message || String(e) }
}
