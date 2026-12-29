// حالة الجهاز بعد «تحديث»: الموقع ما يقولش إن البيانات اتحدثت إلا لما يوصل رفع
// جديد فعلاً. الفرع اللي طلبنا منه يرفع وماوصلش منه حاجة = «الجهاز مش متصل»،
// حتى لو آخر رفع كان قريب.
// التشغيل: npm run test:sync-truth

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { branchHealth, deviceState, refreshVerdict } from '../src/lib/health.ts'

const branch = (id, lastSeenAt) => ({
  id,
  name: `فرع ${id}`,
  city: 'كفر الشيخ',
  currency: 'EGP',
  isOpen: true,
  opensAt: '09:00',
  closesAt: '23:00',
  lastSeenAt
})

const minutesAgo = (minutes) => new Date(Date.now() - minutes * 60_000).toISOString()

test('فرع رفع حالًا: الجهاز متصل', () => {
  const health = branchHealth(branch('a', minutesAgo(3)))
  assert.equal(health.state, 'live')
  assert.equal(deviceState(health), 'online')
})

test('فرع عدّى عليه أكتر من ساعتين: الجهاز مش متصل', () => {
  const health = branchHealth(branch('b', minutesAgo(180)))
  assert.equal(health.state, 'stale')
  assert.equal(deviceState(health), 'offline')
})

test('فرع عمره ما رفع: مش متصل، ومفيش آخر رفع نقوله', () => {
  const health = branchHealth(branch('c', null))
  assert.equal(health.state, 'never')
  assert.equal(deviceState(health), 'never')
})

test('طلبنا رفع وماوصلش: مش متصل حتى لو آخر رفع قريب', () => {
  const lastSeen = minutesAgo(20)
  const health = branchHealth(branch('d', lastSeen))
  const check = { branchId: 'd', requestedAt: Date.now(), arrived: false }
  assert.equal(deviceState(health, check), 'offline')
})

test('وصل رفع بعد الطلب: متصل', () => {
  const health = branchHealth(branch('e', minutesAgo(1)))
  const check = { branchId: 'e', requestedAt: Date.now() - 120_000, arrived: true }
  assert.equal(deviceState(health, check), 'online')
})

test('رفع جديد بعد طلب قديم ماوصلش فيه حاجة: متصل تاني', () => {
  const health = branchHealth(branch('f', minutesAgo(2)))
  const check = { branchId: 'f', requestedAt: Date.now() - 10 * 60_000, arrived: false }
  assert.equal(deviceState(health, check), 'online')
})

test('الحكم على التحديث: الفرق في آخر رفع بس هو اللي بيتحسب وصول', () => {
  const before = [branch('g', minutesAgo(200)), branch('h', minutesAgo(30))]
  const after = [branch('g', minutesAgo(200)), branch('h', minutesAgo(0))]
  const verdicts = refreshVerdict(before, after, Date.now())
  const g = verdicts.find((item) => item.branchId === 'g')
  const h = verdicts.find((item) => item.branchId === 'h')
  assert.equal(g.arrived, false)
  assert.equal(h.arrived, true)
  assert.equal(h.state, 'live')
})

test('فرع مش موجود في الرد بعد الطلب بيتحسب ماوصلش', () => {
  const before = [branch('i', minutesAgo(10))]
  const verdicts = refreshVerdict(before, [], Date.now())
  assert.equal(verdicts[0].arrived, false)
  assert.equal(verdicts[0].lastSeenAt, before[0].lastSeenAt)
})
