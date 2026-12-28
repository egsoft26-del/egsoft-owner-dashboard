// تفاصيل الأوردر الملغي: الشاشة بتفتح باللي الموقع عارفه، والسؤال بيمشي بسرعة
// من غير ما يستنى الجهاز. التشغيل: npm run test:order-detail

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { parseOrderDetail, pollDelay, pollOrderDetail } from '../src/lib/orderDetailCore.ts'

const INPUT = { branchId: 'b1', invoiceRef: 'INV-1042', businessDate: '2026-12-28' }

const DETAIL = {
  found: true,
  order: {
    id: 'ord-1',
    invoice_number: 'INV-1042',
    order_number: '17',
    order_type: 'delivery',
    table_label: '',
    status: 'cancelled',
    customer: { name: 'أحمد', phone: '01028808164', address: 'شارع ١' },
    cashier: 'منى',
    created_at: '2026-12-28T18:10:00+02:00',
    cancelled_at: '2026-12-28T18:25:00+02:00',
    cancelled_by: 'منى',
    cancel_reason: 'العميل غيّر رأيه',
    currency: 'EGP',
    items: [
      { name: 'كشري', variant: 'وسط', qty: 2, unit_price: 45, line_total: 90, note: '' },
      { name: 'بيبسي', variant: '', qty: 1, unit_price: 15, line_total: 15, note: 'من غير تلج' }
    ],
    totals: { subtotal: 105, discount: 5, service: 0, tax: 0, delivery: 10, wifi: 0, total: 110, paid: 0 },
    payments: [{ method: 'cash', amount: 0 }]
  }
}

/** ساعة وهمية: الوقت بيمشي بالـ sleep، فالتستات بتحسب بالميلي ثانية من غير انتظار حقيقي. */
function device({ answerAt = Infinity, kind = 'answered', detail = DETAIL, note = '', failRequest = null }) {
  let t = 0
  const calls = []
  const deps = {
    now: () => t,
    sleep: (ms) => {
      t += ms
      return Promise.resolve()
    },
    call: async (name, args) => {
      calls.push({ name, at: t, args })
      if (name === 'request_order_detail') {
        if (failRequest) return failRequest
        return { ok: true, request_id: 'req-1' }
      }
      if (name === 'order_detail_result') {
        if (t < answerAt) return { ok: true, status: 'pending' }
        if (kind === 'answered') return { ok: true, status: 'answered', detail }
        if (kind === 'not_found') return { ok: true, status: 'not_found', note }
        return { ok: true, status: 'expired' }
      }
      throw new Error('دالة مش معروفة: ' + name)
    }
  }
  return { deps, calls, at: () => t }
}

test('رد الجهاز الكامل بيتحوّل لشكل ثابت، والناقص بياخد قيمة آمنة', () => {
  const order = parseOrderDetail(DETAIL)
  assert.ok(order)
  assert.equal(order.invoiceNumber, 'INV-1042')
  assert.equal(order.kind, 'delivery')
  assert.equal(order.customerName, 'أحمد')
  assert.equal(order.items.length, 2)
  assert.equal(order.items[1].note, 'من غير تلج')
  assert.equal(order.totals.total, 110)
  assert.equal(order.payments[0].amount, 0)

  assert.equal(parseOrderDetail({ found: false }), null)
  assert.equal(parseOrderDetail({ found: true, order: {} }), null)

  const bare = parseOrderDetail({ found: true, order: { id: 'x' } })
  assert.equal(bare.items.length, 0)
  assert.equal(bare.totals.total, 0)
  assert.equal(bare.customerName, '')
})

test('أول سؤال بيتبعت على طول، من غير نوم ثانيتين قبله', async () => {
  const fake = device({ answerAt: 0 })
  const result = await pollOrderDetail(fake.deps, INPUT)
  assert.equal(result.state, 'ready')
  const asked = fake.calls.find((call) => call.name === 'request_order_detail')
  assert.equal(asked.at, 0)
  // الجهاز كان جاهز من الأول: الرد لازم يتقرا في أقل من نص ثانية.
  assert.ok(fake.at() < 500, 'الرد الجاهز اتأخر ' + fake.at() + 'ms')
})

test('جهاز بيرد بعد 5 ثواني: الرد يتقرا في خلال ثانية من ردّه', async () => {
  const fake = device({ answerAt: 5000 })
  const result = await pollOrderDetail(fake.deps, INPUT)
  assert.equal(result.state, 'ready')
  assert.ok(fake.at() >= 5000)
  assert.ok(fake.at() - 5000 <= 1200, 'اتأخر ' + (fake.at() - 5000) + 'ms بعد رد الجهاز')
})

test('جهاز ساكت: بنقف عند الوقت المحدد وبنسيب الشاشة تكمّل باللي معاها', async () => {
  const fake = device({ answerAt: Infinity })
  const result = await pollOrderDetail(fake.deps, INPUT, { timeoutMs: 3000 })
  assert.equal(result.state, 'timeout')
  assert.ok(fake.at() >= 3000, 'وقف قبل الوقت: ' + fake.at())
  assert.ok(fake.at() < 5000, 'عدّى الوقت بكتير: ' + fake.at())
})

test('مفيش طلبات جديدة بعد ما الشاشة تتقفل', async () => {
  const fake = device({ answerAt: Infinity })
  let alive = true
  const result = await pollOrderDetail(fake.deps, INPUT, {
    timeoutMs: 30000,
    alive: () => alive,
    onProgress: (progress) => {
      if (progress.attempt === 2) alive = false
    }
  })
  assert.equal(result.state, 'timeout')
  const polls = fake.calls.filter((call) => call.name === 'order_detail_result')
  assert.ok(polls.length <= 3, 'فضل بيسأل بعد ما اتقفلت: ' + polls.length)
})

test('الأوردر اللي اتشال من الجهاز بيرجع «مش موجود» بملاحظته', async () => {
  const fake = device({ answerAt: 1000, kind: 'not_found', note: 'اليوم اتقفل' })
  const result = await pollOrderDetail(fake.deps, INPUT)
  assert.equal(result.state, 'missing')
  assert.equal(result.note, 'اليوم اتقفل')
})

test('الطلب نفسه لو مابعتش، الشاشة بتقول ليه', async () => {
  const fake = device({ failRequest: { ok: false, error: 'رقم الفاتورة ناقص.' } })
  const result = await pollOrderDetail(fake.deps, INPUT)
  assert.equal(result.state, 'error')
  assert.equal(result.message, 'رقم الفاتورة ناقص.')
})

test('التقدّم بيوصل للشاشة: أول حالة «بنسأل» قبل أي شبكة، وبعدها الوقت اللي عدّى', async () => {
  const fake = device({ answerAt: 2000 })
  const seen = []
  await pollOrderDetail(fake.deps, INPUT, { onProgress: (progress) => seen.push(progress) })
  assert.equal(seen[0].phase, 'asking')
  assert.equal(seen[0].elapsedMs, 0)
  const waiting = seen.filter((progress) => progress.phase === 'waiting')
  assert.ok(waiting.length >= 1)
  assert.ok(waiting[waiting.length - 1].elapsedMs > 0)
  assert.equal(seen[seen.length - 1].phase, 'ready')
})

test('فترات السؤال بتبدأ فورية وبتهدى بعد كده', () => {
  assert.equal(pollDelay(0), 0)
  assert.ok(pollDelay(1) <= 500)
  assert.ok(pollDelay(3) <= 1000)
  assert.equal(pollDelay(20), 1000)
  let total = 0
  for (let attempt = 0; attempt < 6; attempt += 1) total += pollDelay(attempt)
  assert.ok(total <= 3500, 'أول ٦ سؤالات خدت ' + total + 'ms')
})
