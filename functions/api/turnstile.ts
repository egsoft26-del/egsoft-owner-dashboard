/**
 * التحقق من توكن Turnstile على السيرفر.
 *
 * المفتاح السري في Cloudflare Pages → المشروع → Settings → Variables and secrets
 * باسم TURNSTILE_SECRET. لو مش متحط، الدالة بترجّع ok وبتعدّي — عشان الموقع
 * ما يقفش قبل ما المفتاح يتظبط. أول ما المفتاح يتسجّل، التحقق بيشتغل لوحده.
 */

type Context = {
  request: Request
  env: Record<string, string | undefined>
}

const SITEVERIFY = 'https://challenges.cloudflare.com/turnstile/v0/siteverify'

function reply(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store'
    }
  })
}

export async function onRequestPost(context: Context): Promise<Response> {
  const secret = (context.env.TURNSTILE_SECRET ?? '').trim()
  if (!secret) return reply({ ok: true, skipped: true })

  let token = ''
  try {
    const body = (await context.request.json()) as { token?: unknown }
    token = typeof body?.token === 'string' ? body.token.trim() : ''
  } catch {
    token = ''
  }
  if (!token) return reply({ ok: false, error: 'missing-token' }, 400)

  const form = new FormData()
  form.append('secret', secret)
  form.append('response', token)
  const ip = context.request.headers.get('cf-connecting-ip')
  if (ip) form.append('remoteip', ip)

  try {
    const response = await fetch(SITEVERIFY, { method: 'POST', body: form })
    const result = (await response.json()) as { success?: boolean; 'error-codes'?: string[] }
    const ok = result.success === true
    return reply({ ok, errors: result['error-codes'] ?? [] }, ok ? 200 : 403)
  } catch {
    // Cloudflare نفسه مش رادّ: منقفلش الموقع على المالك بسببه
    return reply({ ok: true, skipped: true, error: 'siteverify-unreachable' })
  }
}
