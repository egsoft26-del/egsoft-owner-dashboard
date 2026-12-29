// أكثر الأصناف مبيعًا: الوحدة اللي جاية من التطبيق («دقيقة» للواي فاي، «قطعة» لغيره).
// التشغيل: npm run test:top-items

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { formatQuantity } from '../src/lib/format.ts'
import { mergeItems } from '../src/lib/aggregate.ts'

const day = (items) => [{ items }]

test('الكمية بتتعرض بالوحدة اللي التطبيق بعتها', () => {
  assert.deepEqual(formatQuantity(120, 'دقيقة'), { value: '120', unit: 'دقيقة' })
  assert.deepEqual(formatQuantity(3, 'قطعة'), { value: '3', unit: 'قطعة' })
})

test('من غير وحدة: «مرة» زي الأول، مش فراغ', () => {
  assert.deepEqual(formatQuantity(4), { value: '4', unit: 'مرة' })
  assert.deepEqual(formatQuantity(4, ''), { value: '4', unit: 'مرة' })
  assert.deepEqual(formatQuantity(4, '   '), { value: '4', unit: 'مرة' })
})

test('التجميع بين الأيام بيحافظ على الوحدة', () => {
  const merged = mergeItems(
    day([
      { id: 'wifi', name: 'واي فاي', category: 'واي فاي', quantity: 60, revenue: 10, unit: 'دقيقة' },
      { id: 'p1', name: 'فطيرة', category: 'فطير', quantity: 2, revenue: 560, unit: 'قطعة' }
    ]).concat(day([{ id: 'wifi', name: 'واي فاي', category: 'واي فاي', quantity: 60, revenue: 10, unit: 'دقيقة' }]))
  )
  const wifi = merged.find((item) => item.id === 'wifi')
  const pie = merged.find((item) => item.id === 'p1')
  assert.equal(wifi.quantity, 120, 'دقايق الواي فاي ما اتجمعتش')
  assert.equal(wifi.unit, 'دقيقة')
  assert.equal(pie.unit, 'قطعة')
})

test('رفع قديم من غير وحدة ما بيكسرش التجميع', () => {
  const merged = mergeItems(day([{ id: 'p2', name: 'بيبسي', category: 'مشروبات', quantity: 3, revenue: 45 }]))
  assert.equal(merged[0].quantity, 3)
  assert.equal(merged[0].unit, undefined)
  assert.deepEqual(formatQuantity(merged[0].quantity, merged[0].unit), { value: '3', unit: 'مرة' })
})
