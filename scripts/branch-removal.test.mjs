// إزالة فرع من حساب المالك: الشاشة بتقول حالة الجهاز قبل الشيل، والنص
// بيتحسب من آخر رفع. التشغيل: npm run test:branch-removal

import { test } from 'node:test'
import assert from 'node:assert/strict'
import {
  REMOVAL_STALE_MINUTES,
  removalDoneNote,
  removalInfo,
  removalNote
} from '../src/lib/branchRemovalCore.ts'
import { STALE_AFTER_MINUTES } from '../src/lib/health.ts'

const NOW = Date.parse('2026-12-28T21:00:00+02:00')
const ago = (minutes) => new Date(NOW - minutes * 60000).toISOString()

test('حد «الفرع مش بيرفع» هو نفسه في الشاشة والموقع', () => {
  assert.equal(REMOVAL_STALE_MINUTES, STALE_AFTER_MINUTES)
})

test('جهاز رفع قبل شوية بيتحسب شغال', () => {
  const info = removalInfo(ago(5), NOW)
  assert.equal(info.state, 'live')
  assert.equal(info.minutes, 5)
})

test('جهاز عدّى عليه أكتر من ساعتين بيتحسب ميت', () => {
  assert.equal(removalInfo(ago(121), NOW).state, 'stale')
  assert.equal(removalInfo(ago(60 * 24 * 3), NOW).state, 'stale')
  assert.equal(removalInfo(ago(120), NOW).state, 'stale')
})

test('فرع عمره ما رفع ليه حالته لوحده', () => {
  assert.equal(removalInfo(null, NOW).state, 'never')
  assert.equal(removalInfo('', NOW).state, 'never')
  assert.equal(removalInfo('مش تاريخ', NOW).state, 'never')
})

test('التأكيد بيقول للمالك إن الجهاز لسه شغال بدل ما يسيبها مبهمة', () => {
  const live = removalNote('live', '5 دقائق')
  assert.match(live, /لسه بيرفع/)
  assert.match(live, /5 دقائق/)
  assert.match(live, /هيفضل يرفع/)
})

test('التأكيد للفرع الميت بيقول إن البيانات بتتشال لوحدها بعد 60 يوم', () => {
  const stale = removalNote('stale', '3 أيام')
  assert.match(stale, /مش بيرفع من 3 أيام/)
  assert.match(stale, /60 يوم/)
})

test('بعد الإزالة: الجهاز الشغال بيتقال عليه إنه هيفضل يرفع', () => {
  assert.match(removalDoneNote('كفر الشيخ', true), /هيفضل يرفع/)
  assert.match(removalDoneNote('كفر الشيخ', false), /بكود المطعم وكود الفرع/)
})
