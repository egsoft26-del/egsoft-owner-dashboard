// رقم العميل على صفحة طلب المنيو: الأرقام اللي بيكتبها المصري فعلاً (بأرقام عربية،
// بمسافات أو شرطات، وبـ +20) لازم تتقبل وتتحوّل لصيغة واحدة قبل ما تتبعت.
// التشغيل: npm run test:phone

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { isPhoneNumber, normalizePhone } from '../src/lib/phone.ts'

test('الرقم المصري العادي بيتقبل زي ما هو', () => {
  assert.equal(normalizePhone('01028808164'), '01028808164')
  assert.ok(isPhoneNumber('01028808164'))
})

test('أرقام الكيبورد العربي والهندي بتتحوّل لإنجليزية', () => {
  assert.equal(normalizePhone('٠١٠٢٨٨٠٨١٦٤'), '01028808164')
  assert.equal(normalizePhone('۰۱۰۲۸۸۰۸۱۶۴'), '01028808164')
  assert.ok(isPhoneNumber('٠١٠٢٨٨٠٨١٦٤'))
})

test('المسافات والشرطات والأقواس مش بتخلي الرقم غلط', () => {
  assert.equal(normalizePhone('0102 880 8164'), '01028808164')
  assert.equal(normalizePhone('0102-880-8164'), '01028808164')
  assert.equal(normalizePhone('(0102) 880.8164'), '01028808164')
  assert.ok(isPhoneNumber('0102 880 8164'))
})

test('+20 و0020 و20 بيتحوّلوا لصيغة 01', () => {
  assert.equal(normalizePhone('+201028808164'), '01028808164')
  assert.equal(normalizePhone('+20 102 880 8164'), '01028808164')
  assert.equal(normalizePhone('00201028808164'), '01028808164')
  assert.equal(normalizePhone('201028808164'), '01028808164')
  assert.ok(isPhoneNumber('+201028808164'))
})

test('اللي مش رقم فعلاً بيترفض', () => {
  assert.equal(isPhoneNumber(''), false)
  assert.equal(isPhoneNumber('abc'), false)
  assert.equal(isPhoneNumber('12345'), false)
  assert.equal(isPhoneNumber('0102880816'), false)
  assert.equal(isPhoneNumber('0202880816'), true)
})
