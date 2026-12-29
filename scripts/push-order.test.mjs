// تشفير إشعار Web Push وتوقيعه: الاختبار بيتأكد إن اللي بيتبعت فعلاً هو اللي
// المتصفح يقدر يفكّه (aes128gcm) وإن توقيع VAPID بيتحقق منه بالمفتاح العام.
// التشغيل: npm run test:push

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { encryptPayload, vapidHeader, b64uToBytes, bytesToB64u } from '../functions/api/push-order.ts'

const encoder = new TextEncoder()
const decoder = new TextDecoder()

function concat(...parts) {
  const total = parts.reduce((sum, part) => sum + part.length, 0)
  const out = new Uint8Array(total)
  let offset = 0
  for (const part of parts) {
    out.set(part, offset)
    offset += part.length
  }
  return out
}

async function hkdf(salt, ikm, info, length) {
  const key = await crypto.subtle.importKey('raw', ikm, 'HKDF', false, ['deriveBits'])
  const bits = await crypto.subtle.deriveBits({ name: 'HKDF', hash: 'SHA-256', salt, info }, key, length * 8)
  return new Uint8Array(bits)
}

/** زي ما المتصفح بيفك الإشعار: المفتاح الخاص اللي عنده + المفتاح المؤقت اللي في الهيدر */
async function decryptAsBrowser(body, uaPrivate, uaPublic, authSecret) {
  const salt = body.slice(0, 16)
  const idlen = body[20]
  const asPublic = body.slice(21, 21 + idlen)
  const ciphertext = body.slice(21 + idlen)

  const asKey = await crypto.subtle.importKey('raw', asPublic, { name: 'ECDH', namedCurve: 'P-256' }, false, [])
  const ecdh = new Uint8Array(await crypto.subtle.deriveBits({ name: 'ECDH', public: asKey }, uaPrivate, 256))

  const keyInfo = concat(encoder.encode('WebPush: info\u0000'), uaPublic, asPublic)
  const ikm = await hkdf(authSecret, ecdh, keyInfo, 32)
  const cek = await hkdf(salt, ikm, encoder.encode('Content-Encoding: aes128gcm\u0000'), 16)
  const nonce = await hkdf(salt, ikm, encoder.encode('Content-Encoding: nonce\u0000'), 12)

  const aesKey = await crypto.subtle.importKey('raw', cek, 'AES-GCM', false, ['decrypt'])
  const plaintext = new Uint8Array(
    await crypto.subtle.decrypt({ name: 'AES-GCM', iv: nonce, tagLength: 128 }, aesKey, ciphertext)
  )
  // آخر بايت في السجل الأخير علامة الحشو
  const end = plaintext[plaintext.length - 1] === 2 ? plaintext.length - 1 : plaintext.length
  return decoder.decode(plaintext.slice(0, end))
}

async function browserSubscription() {
  const keys = await crypto.subtle.generateKey({ name: 'ECDH', namedCurve: 'P-256' }, true, ['deriveBits'])
  const publicRaw = new Uint8Array(await crypto.subtle.exportKey('raw', keys.publicKey))
  const authSecret = crypto.getRandomValues(new Uint8Array(16))
  return { privateKey: keys.privateKey, publicRaw, authSecret }
}

test('المتصفح بيفك نص الإشعار زي ما اتبعت', async () => {
  const ua = await browserSubscription()
  const notification = {
    title: 'طلبك اتأكد',
    body: 'المطبخ استلم طلبك — رقم الفاتورة 42',
    url: 'https://egsoft-owner-dashboard.pages.dev/#/t/abc123',
    tag: 'order-1'
  }

  const { body } = await encryptPayload(
    ua.publicRaw,
    ua.authSecret,
    encoder.encode(JSON.stringify(notification))
  )

  const decrypted = JSON.parse(await decryptAsBrowser(body, ua.privateKey, ua.publicRaw, ua.authSecret))
  assert.deepEqual(decrypted, notification)
})

test('نفس الحمولة بتطلع مختلفة كل مرة (salt جديد)', async () => {
  const ua = await browserSubscription()
  const payload = encoder.encode('hello')
  const first = await encryptPayload(ua.publicRaw, ua.authSecret, payload)
  const second = await encryptPayload(ua.publicRaw, ua.authSecret, payload)
  assert.notDeepEqual([...first.body], [...second.body])
})

test('توقيع VAPID بيتحقق منه بالمفتاح العام، وبيحمل aud وsub صح', async () => {
  const pair = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify'])
  const jwk = await crypto.subtle.exportKey('jwk', pair.privateKey)
  const rawPublic = new Uint8Array(await crypto.subtle.exportKey('raw', pair.publicKey))
  const publicKey = bytesToB64u(rawPublic)

  const endpoint = 'https://fcm.googleapis.com/fcm/send/abc123'
  const token = await vapidHeader(endpoint, jwk, 'mailto:owner@example.com')
  const [headerPart, payloadPart, signaturePart] = token.split('.')

  const header = JSON.parse(decoder.decode(b64uToBytes(headerPart)))
  const payload = JSON.parse(decoder.decode(b64uToBytes(payloadPart)))
  assert.equal(header.alg, 'ES256')
  assert.equal(payload.aud, 'https://fcm.googleapis.com')
  assert.equal(payload.sub, 'mailto:owner@example.com')
  assert.ok(payload.exp > Math.floor(Date.now() / 1000))

  const verifyKey = await crypto.subtle.importKey(
    'raw',
    b64uToBytes(publicKey),
    { name: 'ECDSA', namedCurve: 'P-256' },
    false,
    ['verify']
  )
  const ok = await crypto.subtle.verify(
    { name: 'ECDSA', hash: 'SHA-256' },
    verifyKey,
    b64uToBytes(signaturePart),
    encoder.encode(`${headerPart}.${payloadPart}`)
  )
  assert.equal(ok, true)
})

test('المفتاح العام ٦٥ بايت غير مضغوط', async () => {
  const ua = await browserSubscription()
  assert.equal(ua.publicRaw.length, 65)
  assert.equal(ua.publicRaw[0], 4)
})
