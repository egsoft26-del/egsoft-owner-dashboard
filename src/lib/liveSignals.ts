import { supabase } from './supabase'

/**
 * إشارات فورية بين الموقع والبرنامج على نفس قناة السوكيت.
 *
 * القاعدة: الإشارة عمرها ما بتشيل بيانات. بتقول بس «فيه حاجة جديدة»، واللي
 * وصله بيسأل مصدر الحقيقة بنفسه (دالة على القاعدة أو قراءة عادية). عشان كده:
 *   • لو الإشارة ضاعت (سوكيت قطع، تاب اتقفل بعد الإرسال) مفيش حاجة بتضيع —
 *     السؤال الاحتياطي بيلقطها.
 *   • اللي بيبعت إشارة مش قادر يزوّر بيانات، أسوأ حاجة يعملها إنه يخلي حد
 *     يسأل بدل ما يستنى.
 *
 * القناة عامة بلا صلاحيات إضافية على القاعدة، فمفيش أي تغيير مطلوب على المشروع.
 */
export type LiveEvent = 'order' | 'decided' | 'sync' | 'synced'
export type LiveHandler = (event: LiveEvent, payload: Record<string, unknown>) => void

const CHANNEL = 'egsoft-live'
const EVENTS: LiveEvent[] = ['order', 'decided', 'sync', 'synced']
/** السوكيت اللي بيسكت كل ده بنعيد فتحه بدل ما نستنى معجزة. */
const STALE_MS = 25_000

type Channel = ReturnType<NonNullable<typeof supabase>['channel']>

let channel: Channel | null = null
let healthy = false
let healthyAt = 0
let watchdog = 0
const handlers = new Map<LiveEvent, Set<LiveHandler>>()

/** السوكيت شغال دلوقتي؟ الشاشات بتخفف السؤال الاحتياطي وهي متطمنة. */
export const liveHealthy = () => healthy

const deliver = (event: LiveEvent, payload: unknown) => {
  const set = handlers.get(event)
  if (!set || !set.size) return
  const body = payload && typeof payload === 'object' ? (payload as Record<string, unknown>) : {}
  for (const handler of Array.from(set)) {
    try {
      handler(event, body)
    } catch {
      // إشارة واحدة ما توقفش الباقي
    }
  }
}

const teardown = () => {
  if (!channel) return
  try {
    void supabase?.removeChannel(channel)
  } catch {
    // القناة اتشالت خلاص
  }
  channel = null
}

const connect = () => {
  if (!supabase) return
  teardown()
  const next = supabase.channel(CHANNEL, { config: { broadcast: { self: false } } })
  for (const event of EVENTS) {
    next.on('broadcast', { event }, (message: { payload?: unknown }) => deliver(event, message?.payload))
  }
  channel = next
  next.subscribe((status) => {
    healthy = status === 'SUBSCRIBED'
    if (healthy) healthyAt = Date.now()
  })
}

const ensure = () => {
  if (!supabase) return
  if (!channel) connect()
  if (watchdog) return
  // سوكيت ساكت من غير سبب (تاب في الخلفية، شبكة اتغيرت): بنعيد الفتح.
  watchdog = window.setInterval(() => {
    if (!channel) return
    if (!healthy && Date.now() - healthyAt > STALE_MS) connect()
  }, STALE_MS)
}

/** الاشتراك في إشارة. بيرجع دالة بتلغي الاشتراك. */
export const onLiveSignal = (event: LiveEvent, handler: LiveHandler): (() => void) => {
  let set = handlers.get(event)
  if (!set) {
    set = new Set()
    handlers.set(event, set)
  }
  set.add(handler)
  ensure()
  return () => {
    const current = handlers.get(event)
    if (!current) return
    current.delete(handler)
  }
}

/**
 * بعت إشارة. مش بنستنى رد ومش بنطالب بالتوصيل: لو السوكيت مقفول بنرجع false
 * واللي بيبعت بيعتمد على السؤال الاحتياطي عنده.
 */
export const sendLiveSignal = (event: LiveEvent, payload: Record<string, unknown> = {}): boolean => {
  if (!supabase || !channel || !healthy) return false
  try {
    void channel.send({ type: 'broadcast', event, payload: { ...payload, at: Date.now() } })
    return true
  } catch {
    return false
  }
}
