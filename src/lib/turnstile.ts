/**
 * Cloudflare Turnstile: كابتشا مجانية بتتحل من غير صور ولا حروف.
 *
 * المفتاح العام (site key) بيتقرا وقت التشغيل من config.json (أو VITE_TURNSTILE_SITE_KEY وقت البناء).
 * لو المفتاح مش موجود، الويدجت ما بتظهرش والموقع بيفضل شغال زي ما هو —
 * عشان ما نكسرش الدخول ولا صفحة الشكوى لو المفتاح اتشال.
 *
 * التوكن اللي الويدجت بترجّعه بيتأكد على السيرفر في functions/api/turnstile.ts
 * بمفتاح سري (TURNSTILE_SECRET) متخزن في Cloudflare Pages، مش في الكود.
 */

import { siteConfig } from './siteConfig'

const SITE_KEY = (): string => siteConfig().turnstileSiteKey

export function turnstileEnabled(): boolean {
  return SITE_KEY() !== ''
}

export function turnstileSiteKey(): string {
  return SITE_KEY()
}

/**
 * بنتأكد من التوكن على السيرفر قبل ما نبعت الدخول أو الشكوى.
 * لو الدالة مش منزّلة (404) أو الشبكة وقعت، بنكمّل عادي: الحدود اللي في قاعدة
 * البيانات هي الحماية الأساسية، والكابتشا طبقة زيادة فوقها مش بديل عنها.
 */
export async function checkTurnstileToken(token: string): Promise<boolean> {
  if (!turnstileEnabled()) return true
  if (!token) return false
  try {
    const response = await fetch('/api/turnstile', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ token })
    })
    if (response.status === 404 || response.status === 405) return true
    if (!response.ok) return false
    const data = (await response.json()) as { ok?: boolean }
    return data.ok === true
  } catch {
    return true
  }
}
