import { useEffect, useMemo, useRef, useState } from 'react'
import { money, priceLabel } from '../lib/menu'
import { enableOrderPush, iosNeedsInstall, pushSupported } from '../lib/push'
import { CategoryChips, useCategoryFilter } from '../components/CategoryTabs'
import {
  loadTable,
  orderStatus,
  submitOrder,
  tableTokenFromHash,
  type CartLine,
  type OrderCategory,
  type OrderItem,
  type OrderState,
  type OrderStatus,
  type TableInfo
} from '../lib/order'
import { liveHealthy, onLiveSignal, sendLiveSignal } from '../lib/liveSignals'
import { LAST_TABLE_KEY } from '../lib/route'

const STORE_PREFIX = 'egsoft-table-order:'
/** الطلب المحفوظ بيفضل معروض ٦ ساعات، بعدها يبقى طلب يوم تاني وبنمسحه */
const SAVED_TTL_MS = 6 * 60 * 60 * 1000
const MAX_QTY = 20
/** لو السيرفر ما ردش في الوقت ده، بنقول للعميل يسأل كابتن الصالة بدل ما يفضل مستني */
const SEND_WAIT_MS = 25_000
/** لو الطلب اتبعت وعدّى الوقت ده من غير رد، بنقول للعميل إنه لسه ما وصلش للكاشير.
 *  خمس دقايق زي ما صاحب المطعم طلب: نفس المدة اللي الطلب بيفضل فيها مستني على اللوحة. */
const CASHIER_WAIT_MS = 5 * 60_000
const DEFAULT_TTL_SECONDS = 300

/**
 * نص الفشل: العميل لازم يعرف حاجتين — إن الطلب ماوصلش، وإن اللي بيعمله هو
 * إنه يرجع لكابتن الصالة. الحالتين مختلفين في الجملة بس.
 */
const SEND_PROBLEM = {
  offline: {
    badge: 'الطلب مابعتش',
    title: 'الطلب ماوصلش للكاشير',
    what: 'النت واقف عندك، فالطلب ما اتبعتش.',
    help: 'ارجع لكابتن الصالة وقوله إن الطلب ماوصلش للكاشير، ولما النت يرجع جرّب تبعته تاني.'
  },
  failed: {
    badge: 'الطلب مابعتش',
    title: 'الطلب ماوصلش للكاشير',
    what: 'حصلت مشكلة والطلب ما اتبعتش.',
    help: 'ارجع لكابتن الصالة وقوله إن الطلب ماوصلش للكاشير، وبعدها جرّب تبعته تاني.'
  },
  unsure: {
    badge: 'مش متأكدين',
    title: 'مش عارفين الطلب وصل ولا لأ',
    what: 'الطلب واخد وقت وماعرفناش نتأكد إنه وصل.',
    help: 'كلّم كابتن الصالة يتأكد الأول، ولو الطلب ماوصلش ابعته تاني.'
  }
}

/**
 * جمل الرفض الخمسة. النص ده هو اللي العميل بيشوفه، ومربوط بالكود اللي الكاشير
 * بيبعته. مفيش أي نص حر من الكاشير بيوصل للعميل.
 */
const REFUSAL_TEXT: Record<string, string> = {
  sold_out: 'الطلب ما اتقبلش: فيه صنف خلص دلوقتي. كلّم الكاشير لو تحب تطلب حاجة تانية.',
  table_busy: 'الطلب ما اتقبلش: الطاولة عليها طلب مفتوح. كلّم الكاشير.',
  closed: 'الطلب ما اتقبلش: المطعم مش بيستقبل طلبات دلوقتي.',
  duplicate: 'الطلب ما اتقبلش: فيه طلب زي ده اتبعت بالفعل.',
  other: 'الطلب ما اتقبلش. كلّم الكاشير.'
}

const refusalText = (code?: string | null) => REFUSAL_TEXT[code ?? ''] ?? REFUSAL_TEXT.other

/**
 * نفس الرفض بس على إضافة لطاولة عليها طلب أصلي: الطلب الأصلي زي ما هو،
 * فمينفعش نقول للعميل إن الأوردر كله اتلغى.
 */
const ADDITION_REFUSAL: Record<string, string> = {
  sold_out: 'الإضافة ما اتقبلتش: فيه صنف خلص دلوقتي. طلبك الأصلي زي ما هو، وكلّم الكاشير لو تحب تضيف حاجة تانية.',
  table_busy: 'الإضافة ما اتقبلتش. طلبك الأصلي زي ما هو، وكلّم الكاشير لو تحب تضيف حاجة.',
  closed: 'الإضافة ما اتقبلتش: المطعم مش بيستقبل طلبات دلوقتي. طلبك الأصلي زي ما هو.',
  duplicate: 'الإضافة ما اتقبلتش: الطلب ده اتبعت قبل كده. طلبك الأصلي زي ما هو.',
  other: 'الإضافة ما اتقبلتش. طلبك الأصلي زي ما هو، وكلّم الكاشير.'
}

const additionRefusalText = (code?: string | null) => ADDITION_REFUSAL[code ?? ''] ?? ADDITION_REFUSAL.other

/** مبلغ الخدمة أو الضريبة على سطر، بنفس تقريب السيرفر (قرش واحد) */
const lineCharge = (amount: number, rate: number) => Number(((Number(amount) || 0) * (Number(rate) || 0) / 100).toFixed(2))

interface Sent {
  id: string
  key: string
  total: number
  expiresAt: string
  label: string
  /** وقت ما الطلب اتبعت: عليه بنحسب امتى نقول إنه لسه ما وصلش */
  sentAt?: string
  /** آخر حالة عرفناها (مستني/اتأكد/ما اتقبلش/خلص وقته)، عشان تفضل معروضة بعد ما يقفل التاب */
  lastState?: OrderState
  /** وقت الحفظ: الطلب القديم بيتشال بعد ٦ ساعات */
  savedAt?: number
}

interface SendProblem {
  badge: string
  title: string
  what: string
  help: string
}

/** وقت إرسال الطلب. الطلبات القديمة في المتصفح مفيهاش الوقت، فبنحسبه من وقت الانتهاء */
const orderStartedAt = (record: Sent, ttlSeconds?: number): number => {
  const saved = Date.parse(record.sentAt ?? '')
  if (Number.isFinite(saved)) return saved
  const expires = Date.parse(record.expiresAt ?? '')
  if (!Number.isFinite(expires)) return 0
  const ttl = Number(ttlSeconds && ttlSeconds > 0 ? ttlSeconds : DEFAULT_TTL_SECONDS)
  return expires - ttl * 1000
}

const lineKey = (itemId: string, variantId: string | null) => `${itemId}|${variantId ?? ''}`

/**
 * صفحة الطلب من الترابيزة: منيو + سلة + إرسال + متابعة.
 * كل حاجة بتحصل من غير تسجيل دخول، والأسعار اللي بتتحسب هنا للعرض بس —
 * السيرفر بيحسبها تاني من نسخته هو.
 */
export function OrderPage() {
  const [token] = useState(tableTokenFromHash())
  const [info, setInfo] = useState<TableInfo | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [notice, setNotice] = useState('')
  const [cart, setCart] = useState<CartLine[]>([])
  const [note, setNote] = useState('')
  const [view, setView] = useState<'menu' | 'cart' | 'status'>('menu')
  const [sending, setSending] = useState(false)
  const [sendProblem, setSendProblem] = useState<SendProblem | null>(null)
  // إشعار الطلب: بنسأل الإذن بعد ما الطلب يتبعت، وبنقول النتيجة بهدوء
  const [pushNote, setPushNote] = useState<'' | 'done' | 'ios' | 'denied' | 'failed'>('')
  const [pushBusy, setPushBusy] = useState(false)
  const [sent, setSent] = useState<Sent | null>(null)
  const [status, setStatus] = useState<OrderStatus | null>(null)
  const [now, setNow] = useState(Date.now())
  const resumed = useRef(false)
  const expiryChecked = useRef(false)
  // قسم واحد بس ظاهر في المرة، والشرايطة بتفلتر في نفس الصفحة
  const { index: activeCategory, pick: pickCategory, listRef } = useCategoryFilter(info?.categories?.length ?? 0)

  // فتح الصفحة: منيو + لو فيه طلب محفوظ من مرة قبل كده نكمّل متابعته
  useEffect(() => {
    if (!token) {
      setError('الرابط مش مظبوط.')
      setLoading(false)
      return
    }
    let cancelled = false
    void loadTable(token).then((result) => {
      if (cancelled) return
      setLoading(false)
      if (!result.ok) {
        setError(result.error ?? 'الصفحة مش متاحة دلوقتي.')
        return
      }
      setInfo(result)
      // بنفتكر الطاولة على الجهاز: أي فتح للجذر بعد كده بيروح عليها
      try {
        window.localStorage.setItem(LAST_TABLE_KEY, token)
      } catch {
        // التخزين مقفول: الصفحة شغالة عادي، بس الجذر مش هيعرف الطاولة
      }
    })

    try {
      const saved = window.localStorage.getItem(STORE_PREFIX + token)
      if (saved) {
        const parsed = JSON.parse(saved) as Sent
        const age = Date.now() - Number(parsed?.savedAt ?? 0)
        if (parsed?.id && parsed?.key && age < SAVED_TTL_MS) {
          // الطلب لسه حديث: بنعرض حالته زي ما سيبناها، وبنسأل عليها تاني فوق
          resumed.current = true
          setSent(parsed)
          setStatus({ ok: true, status: parsed.lastState ?? 'pending' })
          setView('status')
        } else {
          window.localStorage.removeItem(STORE_PREFIX + token)
        }
      }
    } catch {
      // مفيش حاجة محفوظة، عادي
    }

    return () => {
      cancelled = true
    }
  }, [token])

  // عداد الوقت للطلب المستني
  useEffect(() => {
    if (!sent || (status?.status && status.status !== 'pending')) return
    const timer = window.setInterval(() => setNow(Date.now()), 1000)
    return () => window.clearInterval(timer)
  }, [sent, status?.status])

  // متابعة الطلب: القرار بيوصل بإشارة على السوكيت أول ما الكاشير يدوس، وبنقرا
  // الحالة على طول. السؤال الاحتياطي بيفضل شغال (كل 10 ثواني والسوكيت سليم،
  // و3 ثواني لو السوكيت وقع) عشان لو إشارة ضاعت العميل مايفضلش مستني.
  useEffect(() => {
    if (!sent) return
    if (status?.status && status.status !== 'pending') return
    let stopped = false
    let busy = false
    let timer = 0
    const started = Date.now()

    const tick = async () => {
      if (stopped || busy) return
      busy = true
      try {
        const result = await orderStatus(sent.id, sent.key)
        if (stopped) return
        if (result.ok && result.status) setStatus(result)
        if (result.ok && result.status && result.status !== 'pending') return
      } finally {
        busy = false
      }
      if (stopped) return
      const wait = liveHealthy() ? 10_000 : Date.now() - started < 30_000 ? 3000 : 5000
      window.clearTimeout(timer)
      timer = window.setTimeout(() => void tick(), wait)
    }

    timer = window.setTimeout(() => void tick(), 2000)
    // إشارة القرار: نفس الطلب بس، وبنقرا على طول بدل ما نستنى الدورة الجاية.
    const stopSignal = onLiveSignal('decided', (_event, payload) => {
      if (String(payload.orderId ?? '') !== sent.id) return
      window.clearTimeout(timer)
      timer = window.setTimeout(() => void tick(), 0)
    })
    return () => {
      stopped = true
      window.clearTimeout(timer)
      stopSignal()
    }
  }, [sent, status?.status])

  // لما الخمس دقايق تخلص: بنسأل مرة أخيرة، ولو لسه مستني بنقفلها expired عند العميل
  useEffect(() => {
    if (!sent || status?.status !== 'pending' || expiryChecked.current) return
    const left = new Date(sent.expiresAt).getTime() - now
    if (!Number.isFinite(left) || left > 0) return
    expiryChecked.current = true
    void orderStatus(sent.id, sent.key).then((result) => {
      if (result.ok && result.status && result.status !== 'pending') {
        setStatus(result)
        return
      }
      setStatus({ ok: true, status: 'expired', total: sent.total })
    })
  }, [sent, now, status?.status])

  // أول ما الكاشير يقرر، بنرجّع العميل لشاشة الطلب عشان يشوف الرد، حتى لو كان بيراجع المنيو
  const shownResult = useRef('')
  useEffect(() => {
    if (!sent || !status?.status || status.status === 'pending') return
    const key = `${sent.id}:${status.status}`
    if (shownResult.current === key) return
    shownResult.current = key
    setView('status')
  }, [sent, status?.status])

  // الطلب المحفوظ بيفضل موجود بعد القرار، وبنسجل آخر حالة وصلنالها عشان تبان لو رجع
  useEffect(() => {
    if (!token || !sent || !status?.status) return
    try {
      const raw = window.localStorage.getItem(STORE_PREFIX + token)
      if (!raw) return
      const parsed = JSON.parse(raw) as Sent
      if (parsed?.id !== sent.id) return
      if (parsed.lastState === status.status) return
      window.localStorage.setItem(
        STORE_PREFIX + token,
        JSON.stringify({ ...parsed, lastState: status.status, savedAt: parsed.savedAt ?? Date.now() })
      )
    } catch {
      // حاجة بسيطة، مش مشكلة
    }
  }, [status?.status, sent, token])

  const currency = info?.currency ?? 'EGP'
  const subtotal = useMemo(() => cart.reduce((sum, line) => sum + line.price * line.qty, 0), [cart])
  // الخدمة والضريبة بتتحسب على كل سطر بنسبته، زي ما البرنامج بيحسبها في الكاشير بالظبط.
  const serviceTotal = useMemo(() => Number(cart.reduce((sum, line) => sum + lineCharge(line.price * line.qty, line.service_rate), 0).toFixed(2)), [cart])
  const taxTotal = useMemo(() => Number(cart.reduce((sum, line) => sum + lineCharge(line.price * line.qty, line.tax_rate), 0).toFixed(2)), [cart])
  const total = useMemo(() => Number((subtotal + serviceTotal + taxTotal).toFixed(2)), [subtotal, serviceTotal, taxTotal])
  const units = useMemo(() => cart.reduce((sum, line) => sum + line.qty, 0), [cart])

  const add = (item: OrderItem, variant: { id: string; name: string; price: number } | null) => {
    const key = lineKey(item.id, variant?.id ?? null)
    setNotice('')
    setCart((current) => {
      const existing = current.find((line) => line.key === key)
      if (existing) {
        return current.map((line) =>
          line.key === key ? { ...line, qty: Math.min(MAX_QTY, line.qty + 1) } : line
        )
      }
      return [
        ...current,
        {
          key,
          item_id: item.id,
          variant_id: variant?.id ?? null,
          name: item.name,
          variant_name: variant?.name ?? null,
          price: variant?.price ?? item.price,
          qty: 1,
          note: '',
          service_rate: Number(item.service_rate ?? 0),
          tax_rate: Number(item.tax_rate ?? 0)
        }
      ]
    })
  }

  const changeQty = (key: string, delta: number) => {
    setCart((current) =>
      current
        .map((line) => (line.key === key ? { ...line, qty: Math.max(0, Math.min(MAX_QTY, line.qty + delta)) } : line))
        .filter((line) => line.qty > 0)
    )
  }

  // تعليق على صنف واحد بس، مش على الطلب كله
  const setLineNote = (key: string, note: string) => {
    setCart((current) => current.map((line) => (line.key === key ? { ...line, note: note.slice(0, 120) } : line)))
  }

  // بنعيد ضبط السلة على المنيو الجديد: الأسعار بتتحدّث، والأصناف اللي خلصت بتتشال
  const resync = async () => {
    const fresh = await loadTable(token)
    if (!fresh.ok) return
    setInfo(fresh)
    const prices = new Map<string, { price: number; name: string; variant: string | null; service_rate: number; tax_rate: number }>()
    for (const category of fresh.categories ?? []) {
      for (const item of category.items) {
        if (!item.available) continue
        const rates = { service_rate: Number(item.service_rate ?? 0), tax_rate: Number(item.tax_rate ?? 0) }
        prices.set(lineKey(item.id, null), { price: item.price, name: item.name, variant: null, ...rates })
        for (const variant of item.variants) {
          if (!variant.available) continue
          prices.set(lineKey(item.id, variant.id), { price: variant.price, name: item.name, variant: variant.name, ...rates })
        }
      }
    }
    setCart((current) =>
      current.flatMap((line) => {
        const fresh2 = prices.get(line.key)
        if (!fresh2) return []
        return [{ ...line, price: fresh2.price, name: fresh2.name, variant_name: fresh2.variant, service_rate: fresh2.service_rate, tax_rate: fresh2.tax_rate }]
      })
    )
  }

  // الطلب اتبعت فعلاً: بنعرض شاشة المتابعة، وبنحفظه عشان لو الصفحة اتقفلت نكمّل عليه
  const remember = (record: Sent) => {
    setSendProblem(null)
    setSent(record)
    setStatus({ ok: true, status: 'pending' })
    setView('status')
    // إشارة للبرنامج إن فيه طلب جديد، عشان ياخده على طول بدل ما يستنى دورته.
    sendLiveSignal('order', { kind: 'table' })
    try {
      window.localStorage.setItem(STORE_PREFIX + token, JSON.stringify({ ...record, savedAt: Date.now() }))
    } catch {
      // المتصفح رافض يخزّن، مش مشكلة
    }
  }

  const send = async () => {
    if (!cart.length || sending) return
    setSending(true)
    setSendProblem(null)
    setNotice('')

    // بنستنى رد السيرفر، بس مش للأبد: لو ما ردش في الوقت بنقول للعميل يسأل كابتن الصالة
    const attempt = submitOrder(token, cart, note, total)
    let timer = 0
    const slow = new Promise<null>((resolve) => {
      timer = window.setTimeout(() => resolve(null), SEND_WAIT_MS)
    })
    const result = await Promise.race([attempt, slow])
    window.clearTimeout(timer)
    setSending(false)

    if (result === null) {
      // مابنعيدش الإرسال لوحدنا: ممكن الطلب يتسجل مرتين. ولو وصل بعد كده بنكمّل عليه
      setSendProblem(SEND_PROBLEM.unsure)
      void attempt.then((late) => {
        if (!late.ok) return
        remember({
          id: String(late.order_id),
          key: String(late.client_key),
          total: Number(late.total ?? total),
          expiresAt: String(late.expires_at ?? ''),
          label: String(late.table_label ?? info?.table_label ?? ''),
          sentAt: new Date().toISOString()
        })
      })
      return
    }

    if (!result.ok) {
      if (result.price_changed) {
        await resync()
        setNotice(result.error ?? 'الأسعار اتغيّرت. راجع الطلب وجرّب تاني.')
        return
      }
      setSendProblem(result.offline ? SEND_PROBLEM.offline : SEND_PROBLEM.failed)
      return
    }

    remember({
      id: String(result.order_id),
      key: String(result.client_key),
      total: Number(result.total ?? total),
      expiresAt: String(result.expires_at ?? ''),
      label: String(result.table_label ?? info?.table_label ?? ''),
      sentAt: new Date().toISOString()
    })
  }

  const askForPush = async () => {
    if (!sent || pushBusy) return
    setPushBusy(true)
    const result = await enableOrderPush(sent.id, sent.key)
    setPushBusy(false)
    if (result.ok) {
      setPushNote('done')
      return
    }
    if (result.reason === 'ios-install') setPushNote('ios')
    else if (result.reason === 'denied') setPushNote('denied')
    else setPushNote('failed')
  }

  const startAgain = () => {
    setSent(null)
    setStatus(null)
    setNote('')
    setCart([])
    setView('menu')
    try {
      window.localStorage.removeItem(STORE_PREFIX + token)
    } catch {
      // عادي
    }
  }

  if (loading) {
    return (
      <div className="menu-page">
        <div className="menu-shell">
          <p className="menu-loading">بنحمّل المنيو…</p>
        </div>
      </div>
    )
  }

  if (!info || !info.ok) {
    return (
      <div className="menu-page">
        <div className="menu-shell">
          <h1 className="menu-title">المنيو</h1>
          <p className="menu-note">{error || 'الصفحة دي مش متاحة دلوقتي.'}</p>
        </div>
      </div>
    )
  }

  const categories: OrderCategory[] = info.categories ?? []
  const activeCategoryData = categories[Math.min(activeCategory, Math.max(0, categories.length - 1))]
  // الخدمة والضريبة اللي على الأصناف: بنقولها للعميل من أول ما يفتح المنيو،
  // والنسبة بتظهر لو كل الأصناف عليها نفس النسبة.
  const serviceRates = Array.from(new Set(categories.flatMap(category => category.items.map(item => Number(item.service_rate ?? 0))).filter(rate => rate > 0)))
  const taxRates = Array.from(new Set(categories.flatMap(category => category.items.map(item => Number(item.tax_rate ?? 0))).filter(rate => rate > 0)))
  const chargeHint = [
    serviceRates.length ? (serviceRates.length === 1 ? `خدمة ${serviceRates[0]}%` : 'خدمة حسب الصنف') : '',
    taxRates.length ? (taxRates.length === 1 ? `ضريبة ${taxRates[0]}%` : 'ضريبة حسب الصنف') : ''
  ].filter(Boolean).join(' + ')
  const remaining = sent?.expiresAt ? Math.max(0, new Date(sent.expiresAt).getTime() - now) : 0
  const mm = Math.floor(remaining / 60000)
  const ss = Math.floor((remaining % 60000) / 1000)
  const state = status?.status ?? (sent ? 'pending' : null)
  const startedAt = sent ? orderStartedAt(sent, info?.ttl_seconds) : 0
  // عدّى وقت معقول من غير ما الكاشير يستلم: بنقول للعميل بصراحة، وبنكمّل متابعة
  const notReached = Boolean(sent) && state === 'pending' && startedAt > 0 && now - startedAt >= CASHIER_WAIT_MS

  if (view === 'status' && sent) {
    return (
      <div className="menu-page">
        <header className="menu-head">
          <h1 className="menu-title">{info.shop_name}</h1>
          <p className="menu-branch">{info.table_label}</p>
        </header>

        <main className="menu-shell">
          <div className="ord-state">
            {state === 'pending' ? (
              <>
                <div className={`ord-badge ${notReached ? 'no' : 'wait'}`}>
                  {notReached ? 'لسه ما وصلش' : 'مستني التأكيد'}
                </div>
                {notReached ? (
                  <>
                    <h2 className="ord-title">الطلب لسه ما وصلش للكاشير</h2>
                    <p className="ord-sub">
                      مفيش حد استلم طلبك لحد دلوقتي. ارجع لكابتن الصالة وقوله إن الطلب ماوصلش للكاشير،
                      وهو هيتابع معاه.
                    </p>
                    <p className="ord-call-note">الشاشة دي لسه بتتابع الطلب، ولو وصل هتلاقي الرد هنا.</p>
                  </>
                ) : (
                  <>
                    <h2 className="ord-title">الطلب في الطريق للكاشير</h2>
                    <p className="ord-sub">بنستنى الكاشير يستلم الطلب، والشاشة دي هتتحدث لوحدها.</p>
                  </>
                )}
                <p className="ord-total">{money(sent.total, currency)}</p>
                {remaining > 0 ? (
                  <p className="ord-sub">
                    باقي {mm}:{String(ss).padStart(2, '0')}
                  </p>
                ) : (
                  <p className="ord-sub">الوقت خلص، بنتأكد من الحالة…</p>
                )}
                {pushNote === 'done' ? (
                  <p className="ord-call-note">الإشعارات شغالة: هتلاقي إشعار لما الطلب يتأكد أو ما يوصلش.</p>
                ) : pushNote === 'denied' ? (
                  <p className="ord-call-note">الإشعارات مقفولة من المتصفح. تقدر تفتحها من إعدادات الموقع.</p>
                ) : pushNote === 'ios' || (!pushNote && iosNeedsInstall()) ? (
                  <p className="ord-call-note">
                    على الآيفون الإشعار بيشتغل لما تضيف الموقع للشاشة الرئيسية: زر المشاركة ← إضافة إلى الشاشة الرئيسية.
                  </p>
                ) : pushSupported() ? (
                  <div className="ord-push">
                    <p className="ord-call-note">عايز يوصلك إشعار على موبايلك لما الطلب يتأكد أو ما يوصلش؟</p>
                    <button type="button" className="secondarybtn" disabled={pushBusy} onClick={() => void askForPush()}>
                      {pushBusy ? 'لحظة…' : 'شغّل الإشعارات'}
                    </button>
                  </div>
                ) : null}
                {pushNote === 'failed' ? <p className="ord-call-note">مقدرناش نشغّل الإشعارات دلوقتي.</p> : null}

                <button type="button" className="primary-btn" onClick={() => setView('menu')}>
                  اطلب حاجة كمان
                </button>
                <p className="ord-call-note">طلب تاني على نفس الترابيزة من غير ما تستنى رد الأول.</p>
              </>
            ) : null}

            {state === 'accepted' ? (
              <>
                <div className="ord-badge ok">تم التأكيد</div>
                <h2 className="ord-title">تم تأكيد طلبك</h2>
                <p className="ord-sub">المطبخ استلم الطلب.</p>
                {status?.app_order_no ? (
                  <p className="ord-no">رقم الفاتورة عند الكاشير: {status.app_order_no}</p>
                ) : null}
                <p className="ord-total">{money(Number(status?.total ?? sent.total), currency)}</p>
                <button type="button" className="primary-btn" onClick={startAgain}>
                  اطلب حاجة كمان
                </button>
                <p className="ord-call-note">نفس الترابيزة، وطلب جديد لوحده.</p>
              </>
            ) : null}

            {state === 'refused' ? (
              <>
                <div className="ord-badge no">ما اتقبلش</div>
                <h2 className="ord-title">{status?.table_open ? 'الإضافة ما اتقبلتش' : 'الطلب ما اتقبلش'}</h2>
                <p className="ord-sub">{status?.table_open ? additionRefusalText(status?.refuse_code) : refusalText(status?.refuse_code)}</p>
                <button type="button" className="primary-btn" onClick={startAgain}>
                  طلب جديد
                </button>
              </>
            ) : null}

            {state === 'expired' ? (
              <>
                <div className="ord-badge no">خلص وقته</div>
                <h2 className="ord-title">الطلب ماوصلش للكاشير</h2>
                <p className="ord-sub">
                  الطلب ما اتأكدش في خمس دقايق، فبقى لاغي. ارجع لكابتن الصالة وقوله إن الطلب ماوصلش
                  للكاشير، وهو هيتابع معاه — أو ابعته تاني من هنا.
                </p>
                <button
                  type="button"
                  className="primary-btn"
                  onClick={() => {
                    setSent(null)
                    setStatus(null)
                    setView('cart')
                  }}
                >
                  ابعت الطلب تاني
                </button>
              </>
            ) : null}
          </div>
        </main>

        <footer className="menu-foot">
          <span>{info.shop_name}</span>
          <span>{info.table_label}</span>
        </footer>
      </div>
    )
  }

  if (view === 'cart') {
    return (
      <div className="menu-page">
        <header className="menu-head">
          <h1 className="menu-title">السلة</h1>
          <p className="menu-branch">{info.table_label}</p>
        </header>

        <main className="menu-shell">
          {cart.length ? (
            <div className="menu-cat">
              <ul>
                {cart.map((line) => (
                  <li key={line.key}>
                    <div className="mi-top">
                      <span className="mi-name">
                        {line.name}
                        {line.variant_name ? <span className="mi-var"> · {line.variant_name}</span> : null}
                      </span>
                      <span className="mi-price">{money(line.price * line.qty, currency)}</span>
                    </div>
                    <div className="ord-qty">
                      <button type="button" onClick={() => changeQty(line.key, -1)} aria-label="أقل">
                        −
                      </button>
                      <span>{line.qty}</span>
                      <button type="button" onClick={() => changeQty(line.key, 1)} aria-label="أكتر">
                        +
                      </button>
                      <span className="ord-unit">{money(line.price, currency)} للحبة</span>
                    </div>
                    <input
                      className="ord-line-note"
                      value={line.note}
                      maxLength={120}
                      placeholder="تعليق على الصنف ده (اختياري)"
                      onChange={(event) => setLineNote(line.key, event.target.value)}
                    />
                  </li>
                ))}
              </ul>

              <label className="field ord-note">
                ملاحظة للمطبخ (اختياري)
                <textarea
                  value={note}
                  onChange={(event) => setNote(event.target.value.slice(0, 200))}
                  rows={2}
                  placeholder="مثال: بدون بصل"
                />
              </label>

              {notice ? <div className="notice warn">{notice}</div> : null}

              {sendProblem ? (
                <div className="ord-fail" role="alert">
                  <div className="ord-badge no">{sendProblem.badge}</div>
                  <h2 className="ord-title">{sendProblem.title}</h2>
                  <p className="ord-sub">{sendProblem.what}</p>
                  <p className="ord-fail-note">{sendProblem.help}</p>
                </div>
              ) : null}

              {sent && state === 'pending' ? (
                <div className="ord-live">
                  <span>طلبك لسه مستني التأكيد</span>
                  <button type="button" onClick={() => setView('status')}>
                    شوف حالته
                  </button>
                </div>
              ) : null}

              <div className="ord-sum">
                <span>المجموع</span>
                <b>{money(subtotal, currency)}</b>
              </div>
              {serviceTotal > 0 ? (
                <div className="ord-sum ord-sum-line">
                  <span>الخدمة</span>
                  <b>{money(serviceTotal, currency)}</b>
                </div>
              ) : null}
              {taxTotal > 0 ? (
                <div className="ord-sum ord-sum-line">
                  <span>الضريبة</span>
                  <b>{money(taxTotal, currency)}</b>
                </div>
              ) : null}
              <div className="ord-sum ord-sum-total">
                <span>الإجمالي</span>
                <b>{money(total, currency)}</b>
              </div>

              <button className="primary-btn" type="button" onClick={() => void send()} disabled={sending}>
                {sending ? 'بنبعت الطلب…' : sendProblem ? 'جرّب تبعته تاني' : 'إرسال الطلب'}
              </button>
              <button type="button" className="linkbtn" onClick={() => setView('menu')}>
                رجوع للمنيو
              </button>
            </div>
          ) : (
            <p className="menu-note">السلة فاضية.</p>
          )}
        </main>
      </div>
    )
  }

  return (
    <div className="menu-page">
      <header className="menu-head">
        <h1 className="menu-title">{info.shop_name}</h1>
        <p className="menu-branch">
          {info.table_label} · {info.branch_name}
        </p>
        {info.note ? <p className="menu-note">{info.note}</p> : null}
        {chargeHint ? <p className="menu-note ord-charge-hint">{chargeHint} بتتضاف على إجمالي الطلب.</p> : null}
      </header>

      {sent && state === 'pending' ? (
        <div className="ord-live ord-live-top">
          <span>طلبك لسه مستني التأكيد</span>
          <button type="button" onClick={() => setView('status')}>
            شوف حالته
          </button>
        </div>
      ) : null}

      <CategoryChips
        names={categories.map((category) => category.name)}
        active={activeCategory}
        onPick={pickCategory}
      />

      <main className="menu-shell ord-shell" ref={listRef}>
        {activeCategoryData ? (
          <section className="menu-cat">
            <h2>{activeCategoryData.name}</h2>
            {activeCategoryData.description ? <p className="menu-cat-note">{activeCategoryData.description}</p> : null}
            <ul>
              {activeCategoryData.items.map((item) => {
                const inCart = cart
                  .filter((line) => line.item_id === item.id)
                  .reduce((sum, line) => sum + line.qty, 0)
                return (
                  <li key={item.id} className={item.available ? '' : 'off'}>
                    <div className="mi-top">
                      <span className="mi-name">{item.name}</span>
                      <span className="mi-price">{priceLabel(item, currency)}</span>
                    </div>
                    {item.description ? <p className="mi-desc">{item.description}</p> : null}

                    {!item.available ? (
                      <span className="mi-off">غير متوفر</span>
                    ) : item.variants.length ? (
                      <div className="ord-vars">
                        {item.variants.map((variant) => (
                          <button
                            key={variant.id}
                            type="button"
                            className="ord-var"
                            disabled={!variant.available}
                            onClick={() => add(item, variant)}
                          >
                            {variant.name} · {money(variant.price, currency)}
                          </button>
                        ))}
                        {inCart ? <span className="ord-incart">في السلة {inCart}</span> : null}
                      </div>
                    ) : (
                      <div className="ord-vars">
                        <button type="button" className="ord-add" onClick={() => add(item, null)}>
                          أضف للسلة
                        </button>
                        {inCart ? <span className="ord-incart">في السلة {inCart}</span> : null}
                      </div>
                    )}
                  </li>
                )
              })}
            </ul>
          </section>
        ) : (
          <p className="menu-note">المنيو لسه ما اترفعش.</p>
        )}

        {notice ? <div className="notice warn">{notice}</div> : null}
        {error ? <div className="notice warn">{error}</div> : null}
      </main>

      {units > 0 ? (
        <div className="ord-bar">
          <button type="button" className="ord-bar-btn" onClick={() => setView('cart')}>
            <span>
              السلة · {units} {units === 1 ? 'حاجة' : 'حاجات'}
            </span>
            <b>{money(total, currency)}</b>
          </button>
        </div>
      ) : null}

      <footer className="menu-foot">
        <span>{info.shop_name}</span>
        <span>الطلب بيتبعت للكاشير ويتأكد قبل ما يتعمله</span>
      </footer>
    </div>
  )
}
