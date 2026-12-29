import { supabase } from './supabase'

/**
 * إشعارات طلبات الترابيزة (Web Push).
 *
 * العميل بيطلب الإذن بعد ما يبعت الطلب — مش أول ما الصفحة تفتح — وبنقوله ليه.
 * الاشتراك بيتسجل في الداتابيز بمفتاح الطلب اللي معاه هو، والسيرفر بيبعت
 * الإشعار لما الكاشير يقرر، حتى لو التاب مقفول.
 *
 * على الآيفون الإشعارات ما بتشتغلش غير لما الموقع يتضاف للشاشة الرئيسية،
 * فبنقول ده مرة واحدة بهدوء بدل ما نطلب إذن مش هينفع.
 */

export type PushOutcome =
  | { ok: true }
  | { ok: false; reason: 'unsupported' | 'ios-install' | 'denied' | 'dismissed' | 'no-key' | 'failed'; detail?: string }

export function isIos(): boolean {
  const ua = navigator.userAgent
  return /iPad|iPhone|iPod/.test(ua) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1)
}

export function isStandalone(): boolean {
  const modes = ['standalone', 'fullscreen', 'minimal-ui']
  if (modes.some((mode) => window.matchMedia?.(`(display-mode: ${mode})`).matches)) return true
  return (navigator as Navigator & { standalone?: boolean }).standalone === true
}

/** على الآيفون لازم الموقع يكون متضاف للشاشة الرئيسية الأول */
export function iosNeedsInstall(): boolean {
  return isIos() && !isStandalone()
}

export function pushSupported(): boolean {
  return 'serviceWorker' in navigator && 'PushManager' in window && 'Notification' in window
}

function urlBase64ToUint8Array(base64: string): Uint8Array {
  const clean = base64.replace(/-/g, '+').replace(/_/g, '/').replace(/=+$/, '')
  const padded = clean + '='.repeat((4 - (clean.length % 4)) % 4)
  const binary = atob(padded)
  const bytes = new Uint8Array(binary.length)
  for (let i = 0; i < binary.length; i += 1) bytes[i] = binary.charCodeAt(i)
  return bytes
}

async function pushPublicKey(): Promise<string> {
  if (!supabase) return ''
  const { data, error } = await supabase.rpc('push_public_key')
  if (error) return ''
  return typeof data === 'string' ? data : ''
}

/** بيسأل الإذن ويسجّل الاشتراك للطلب ده. بيتنادى بعد ما الطلب يتبعت بس. */
export async function enableOrderPush(orderId: string, clientKey: string): Promise<PushOutcome> {
  if (!pushSupported()) return { ok: false, reason: 'unsupported' }
  if (iosNeedsInstall()) return { ok: false, reason: 'ios-install' }
  if (!supabase) return { ok: false, reason: 'failed', detail: 'offline' }

  const permission = await Notification.requestPermission()
  if (permission === 'denied') return { ok: false, reason: 'denied' }
  if (permission !== 'granted') return { ok: false, reason: 'dismissed' }

  const key = await pushPublicKey()
  if (!key) return { ok: false, reason: 'no-key' }

  try {
    const registration = await navigator.serviceWorker.register('/sw.js', { scope: '/' })
    await navigator.serviceWorker.ready

    const existing = await registration.pushManager.getSubscription()
    const subscription =
      existing ??
      (await registration.pushManager.subscribe({
        userVisibleOnly: true,
        applicationServerKey: urlBase64ToUint8Array(key) as BufferSource
      }))

    const json = subscription.toJSON()
    const p256dh = json.keys?.p256dh ?? ''
    const auth = json.keys?.auth ?? ''
    if (!json.endpoint || !p256dh || !auth) return { ok: false, reason: 'failed', detail: 'empty-subscription' }

    const { data, error } = await supabase.rpc('register_order_push', {
      p_order_id: orderId,
      p_client_key: clientKey,
      p_endpoint: json.endpoint,
      p_p256dh: p256dh,
      p_auth: auth
    })
    if (error) return { ok: false, reason: 'failed', detail: error.message }

    const result = data as { ok?: boolean } | null
    return result?.ok ? { ok: true } : { ok: false, reason: 'failed' }
  } catch (reason) {
    return { ok: false, reason: 'failed', detail: (reason as Error).message }
  }
}
