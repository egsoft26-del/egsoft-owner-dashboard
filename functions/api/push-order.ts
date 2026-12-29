/**
 * إرسال إشعار Web Push لعميل الترابيزة لما طلبه يتأكد أو ما يوصلش.
 *
 * الداتابيز (pg_cron + pg_net) بتنادي الدالة دي كل دقيقة لكل طلب اتقرر عليه
 * وله اشتراك لسه ما اتبعتش. الدالة بتوقّع الطلب بمفتاح VAPID وبتشفّر الحمولة
 * بنفسها (aes128gcm) وتبعت للـ push endpoint اللي المتصفح سجّله.
 *
 * مفيش أي خدمة Push مدفوعة في الطريق: VAPID مفتاح بنعمله بنفسنا، والتشفير
 * والتوقيع هنا، والإرسال من Cloudflare Pages (مجاني).
 *
 * المتغيرات في Cloudflare Pages → المشروع → Settings → Variables and secrets:
 *   PUSH_SECRET      نفس السر اللي في app_settings.push_secret
 *   VAPID_JWK        المفتاح الخاص (JWK JSON) — سر، مش بيتحط في الكود
 *   VAPID_PUBLIC_KEY المفتاح العام بصيغة base64url (65 بايت، غير سرّي)
 *   VAPID_SUBJECT    mailto: أو رابط الموقع
 */

type Context = {
  request: Request
  env: Record<string, string | undefined>
}

interface PushBody {
  secret?: unknown
  endpoint?: unknown
  keys?: { p256dh?: unknown; auth?: unknown }
  title?: unknown
  body?: unknown
  url?: unknown
  tag?: unknown
}

const encoder = new TextEncoder()

function reply(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' }
  })
}

function b64uToBytes(value: string): Uint8Array {
  const clean = value.replace(/-/g, '+').replace(/_/g, '/').replace(/=+$/, '')
  const padded = clean + '='.repeat((4 - (clean.length % 4)) % 4)
  const binary = atob(padded)
  const bytes = new Uint8Array(binary.length)
  for (let i = 0; i < binary.length; i += 1) bytes[i] = binary.charCodeAt(i)
  return bytes
}

function bytesToB64u(bytes: Uint8Array): string {
  let binary = ''
  for (const byte of bytes) binary += String.fromCharCode(byte)
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
}

function concat(...parts: Uint8Array[]): Uint8Array {
  const total = parts.reduce((sum, part) => sum + part.length, 0)
  const out = new Uint8Array(total)
  let offset = 0
  for (const part of parts) {
    out.set(part, offset)
    offset += part.length
  }
  return out
}

async function hkdf(salt: Uint8Array, ikm: Uint8Array, info: Uint8Array, length: number): Promise<Uint8Array> {
  const key = await crypto.subtle.importKey('raw', ikm, 'HKDF', false, ['deriveBits'])
  const bits = await crypto.subtle.deriveBits({ name: 'HKDF', hash: 'SHA-256', salt, info }, key, length * 8)
  return new Uint8Array(bits)
}

/** تشفير الحمولة زي ما المتصفح مستنيها: aes128gcm (RFC 8291) */
async function encryptPayload(
  uaPublic: Uint8Array,
  authSecret: Uint8Array,
  payload: Uint8Array
): Promise<{ body: Uint8Array; asPublic: Uint8Array }> {
  const asKeys = (await crypto.subtle.generateKey({ name: 'ECDH', namedCurve: 'P-256' }, true, [
    'deriveBits'
  ])) as CryptoKeyPair
  const asPublic = new Uint8Array(await crypto.subtle.exportKey('raw', asKeys.publicKey))
  const uaKey = await crypto.subtle.importKey('raw', uaPublic, { name: 'ECDH', namedCurve: 'P-256' }, false, [])
  const ecdh = new Uint8Array(
    await crypto.subtle.deriveBits({ name: 'ECDH', public: uaKey }, asKeys.privateKey, 256)
  )

  const keyInfo = concat(encoder.encode('WebPush: info\u0000'), uaPublic, asPublic)
  const ikm = await hkdf(authSecret, ecdh, keyInfo, 32)
  const salt = crypto.getRandomValues(new Uint8Array(16))
  const cek = await hkdf(salt, ikm, encoder.encode('Content-Encoding: aes128gcm\u0000'), 16)
  const nonce = await hkdf(salt, ikm, encoder.encode('Content-Encoding: nonce\u0000'), 12)

  const aesKey = await crypto.subtle.importKey('raw', cek, 'AES-GCM', false, ['encrypt'])
  const plaintext = concat(payload, new Uint8Array([2]))
  const ciphertext = new Uint8Array(
    await crypto.subtle.encrypt({ name: 'AES-GCM', iv: nonce, tagLength: 128 }, aesKey, plaintext)
  )

  const header = new Uint8Array(16 + 4 + 1 + asPublic.length)
  header.set(salt, 0)
  new DataView(header.buffer).setUint32(16, 4096)
  header[20] = asPublic.length
  header.set(asPublic, 21)

  return { body: concat(header, ciphertext), asPublic }
}

/** توقيع VAPID: JWT من نوع ES256 على أصل عنوان الـ push */
async function vapidHeader(endpoint: string, jwk: JsonWebKey, subject: string): Promise<string> {
  const aud = new URL(endpoint).origin
  const header = bytesToB64u(encoder.encode(JSON.stringify({ typ: 'JWT', alg: 'ES256' })))
  const payload = bytesToB64u(
    encoder.encode(JSON.stringify({ aud, exp: Math.floor(Date.now() / 1000) + 12 * 3600, sub: subject }))
  )
  const signingInput = `${header}.${payload}`

  const key = await crypto.subtle.importKey(
    'jwk',
    { kty: 'EC', crv: 'P-256', x: jwk.x, y: jwk.y, d: jwk.d },
    { name: 'ECDSA', namedCurve: 'P-256' },
    false,
    ['sign']
  )
  const signature = new Uint8Array(
    await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, encoder.encode(signingInput))
  )
  return `${signingInput}.${bytesToB64u(signature)}`
}

export async function onRequestPost(context: Context): Promise<Response> {
  const secret = (context.env.PUSH_SECRET ?? '').trim()
  if (!secret) return reply({ ok: false, error: 'push-not-configured' }, 503)

  let body: PushBody
  try {
    body = (await context.request.json()) as PushBody
  } catch {
    return reply({ ok: false, error: 'bad-json' }, 400)
  }

  if (typeof body.secret !== 'string' || body.secret !== secret) {
    return reply({ ok: false, error: 'forbidden' }, 403)
  }

  const endpoint = typeof body.endpoint === 'string' ? body.endpoint.trim() : ''
  const p256dh = typeof body.keys?.p256dh === 'string' ? body.keys.p256dh.trim() : ''
  const auth = typeof body.keys?.auth === 'string' ? body.keys.auth.trim() : ''
  if (!endpoint || !p256dh || !auth) return reply({ ok: false, error: 'missing-subscription' }, 400)

  let jwk: JsonWebKey
  try {
    jwk = JSON.parse(context.env.VAPID_JWK ?? '') as JsonWebKey
  } catch {
    return reply({ ok: false, error: 'bad-vapid-key' }, 500)
  }
  const publicKey = (context.env.VAPID_PUBLIC_KEY ?? '').trim()
  const subject = (context.env.VAPID_SUBJECT ?? 'mailto:owner@egsoft.app').trim()
  if (!jwk?.d || !publicKey) return reply({ ok: false, error: 'missing-vapid' }, 500)

  const notification = {
    title: typeof body.title === 'string' && body.title ? body.title : 'طلبك على الترابيزة',
    body: typeof body.body === 'string' ? body.body : '',
    url: typeof body.url === 'string' ? body.url : '/',
    tag: typeof body.tag === 'string' ? body.tag : undefined
  }

  try {
    const { body: payload } = await encryptPayload(
      b64uToBytes(p256dh),
      b64uToBytes(auth),
      encoder.encode(JSON.stringify(notification))
    )
    const authorization = await vapidHeader(endpoint, jwk, subject)

    const response = await fetch(endpoint, {
      method: 'POST',
      headers: {
        'Content-Encoding': 'aes128gcm',
        'Content-Type': 'application/octet-stream',
        TTL: '86400',
        Urgency: 'high',
        Authorization: `vapid t=${authorization}, k=${publicKey}`
      },
      body: payload
    })

    const status = response.status
    if (status === 404 || status === 410) {
      return reply({ ok: false, gone: true, status }, 200)
    }
    return reply({ ok: status >= 200 && status < 300, status }, 200)
  } catch (reason) {
    return reply({ ok: false, error: (reason as Error).message }, 502)
  }
}

// للاختبار المحلي: نفس الدوال بتتستخدم في scripts/push-order.test.mjs
export { encryptPayload, vapidHeader, b64uToBytes, bytesToB64u }
