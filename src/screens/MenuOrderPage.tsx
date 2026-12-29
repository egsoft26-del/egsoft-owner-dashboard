import { useEffect, useMemo, useRef, useState } from 'react'
import { money, priceLabel } from '../lib/menu'
import { menuOrderSlugFromAddress, orderPath } from '../lib/route'
import { CategoryChips, useCategoryFilter } from '../components/CategoryTabs'
import {
  contactLine,
  loadMenuOrder,
  menuOrderStatus,
  submitMenuOrder,
  type MenuOrderInfo,
  type MenuOrderKind,
  type MenuOrderStatus
} from '../lib/menuOrder'
import type { CartLine, OrderItem } from '../lib/order'
import { liveHealthy, onLiveSignal, sendLiveSignal } from '../lib/liveSignals'
import { isPhoneNumber } from '../lib/phone'

const STORE_PREFIX = 'egsoft-menu-order:'
const MAX_QTY = 20
/** لو السيرفر ما ردش في الوقت ده، بنقول للعميل إننا مش متأكدين */
const SEND_WAIT_MS = 25_000
const DEFAULT_TTL_SECONDS = 600
const DEFAULT_RESPONSE_MINUTES = 5

const KIND_LABEL: Record<MenuOrderKind, string> = {
  delivery: 'دليفري',
  takeaway: 'تيك أواي'
}

/**
 * نفس جمل صفحة الطاولة، بس من غير «كابتن الصالة»: العميل هنا مش في المحل،
 * فاللي بيعمله إنه يتصل بالمطعم على الرقم اللي مكتوب في إدارة المنيو.
 */
const REFUSAL_TEXT: Record<string, string> = {
  sold_out: 'الطلب ما اتقبلش: فيه صنف خلص دلوقتي. كلّم المطعم لو تحب تطلب حاجة تانية.',
  closed: 'الطلب ما اتقبلش: المطعم مش بيستقبل طلبات دلوقتي.',
  duplicate: 'الطلب ما اتقبلش: فيه طلب زي ده اتبعت بالفعل.',
  outside_area: 'الطلب ما اتقبلش: العنوان بره منطقة التوصيل. كلّم المطعم.',
  other: 'الطلب ما اتقبلش. كلّم المطعم.'
}

const refusalText = (code?: string | null) => REFUSAL_TEXT[code ?? ''] ?? REFUSAL_TEXT.other

const SEND_PROBLEM = {
  offline: {
    badge: 'الطلب مابعتش',
    title: 'الطلب ماوصلش للمطعم',
    what: 'النت واقف عندك، فالطلب ما اتبعتش.',
    help: 'لما النت يرجع جرّب تبعته تاني، أو اتصل بالمطعم.'
  },
  failed: {
    badge: 'الطلب مابعتش',
    title: 'الطلب ماوصلش للمطعم',
    what: 'حصلت مشكلة والطلب ما اتبعتش.',
    help: 'جرّب تبعته تاني، أو اتصل بالمطعم.'
  },
  unsure: {
    badge: 'مش متأكدين',
    title: 'مش عارفين الطلب وصل ولا لأ',
    what: 'الطلب واخد وقت وماعرفناش نتأكد إنه وصل.',
    help: 'استنى شوية والشاشة هتتابع لوحدها، ولو ما وصلش اتصل بالمطعم.'
  }
}

const lineCharge = (amount: number, rate: number) => Number(((Number(amount) || 0) * (Number(rate) || 0) / 100).toFixed(2))
const lineKey = (itemId: string, variantId: string | null) => `${itemId}|${variantId ?? ''}`

// الخدمة والضريبة بنسب نوع الطلب اللي العميل اختاره، زي ما هي متظبطة في البرنامج.
// صنف من غير نسبة = صفر، ومابيظهرش له سطر في الصفحة ولا في الإجمالي.
const ratesFor = (item: OrderItem, kind: MenuOrderKind) => kind === 'delivery'
  ? { service_rate: Number(item.delivery_service_rate ?? 0), tax_rate: Number(item.delivery_tax_rate ?? 0) }
  : { service_rate: Number(item.takeaway_service_rate ?? 0), tax_rate: Number(item.takeaway_tax_rate ?? 0) }

interface Sent {
  id: string
  key: string
  total: number
  expiresAt: string
  kind: MenuOrderKind
  sentAt: string
}

const clockOf = (iso?: string | null) => {
  const at = Date.parse(String(iso || ''))
  if (!Number.isFinite(at)) return ''
  try {
    return new Intl.DateTimeFormat('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', hour: '2-digit', minute: '2-digit' }).format(new Date(at))
  } catch {
    return ''
  }
}

/**
 * صفحة طلب المنيو: العميل بيفتحها من كود QR اللي في إدارة المنيو، بيختار
 * دليفري ولا تيك أواي، بيكتب اسمه ورقمه (والعنوان للدليفري)، وبيبعت.
 * الأسعار المعروضة للعرض بس — السيرفر بيحسبها من منيوه هو.
 */
export function MenuOrderPage() {
  const [slug, setSlug] = useState(menuOrderSlugFromAddress())
  const [info, setInfo] = useState<MenuOrderInfo | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [notice, setNotice] = useState('')
  const [cart, setCart] = useState<CartLine[]>([])
  const [kind, setKind] = useState<MenuOrderKind>('delivery')
  const [name, setName] = useState('')
  const [phone, setPhone] = useState('')
  const [address, setAddress] = useState('')
  const [note, setNote] = useState('')
  const [view, setView] = useState<'menu' | 'cart' | 'status'>('menu')
  const [sending, setSending] = useState(false)
  const [sendProblem, setSendProblem] = useState<{ badge: string; title: string; what: string; help: string } | null>(null)
  const [sent, setSent] = useState<Sent | null>(null)
  const [status, setStatus] = useState<MenuOrderStatus | null>(null)
  const [now, setNow] = useState(Date.now())
  const resumed = useRef(false)
  // قسم واحد بس ظاهر في المرة، والشرايطة بتفلتر في نفس الصفحة
  const { index: activeCategory, pick: pickCategory, listRef } = useCategoryFilter(info?.categories?.length ?? 0)

  useEffect(() => {
    if (!slug) {
      setError('الرابط مش مظبوط.')
      setLoading(false)
      return
    }
    let cancelled = false
    void loadMenuOrder(slug).then((result) => {
      if (cancelled) return
      setLoading(false)
      if (!result.ok) {
        setError(result.error ?? 'الصفحة مش متاحة دلوقتي.')
        return
      }
      setInfo(result)
      // رابط قديم: بنكمل بعنوان الفرع الحالي، عشان الطلب يتبعت بالعنوان الصح
      if (result.slug && result.slug !== slug) {
        window.history.replaceState(null, '', orderPath(result.slug))
        setSlug(result.slug)
      }
    })

    try {
      const saved = window.sessionStorage.getItem(STORE_PREFIX + slug)
      if (saved) {
        const parsed = JSON.parse(saved) as Sent
        if (parsed?.id && parsed?.key) {
          resumed.current = true
          setSent(parsed)
          setKind(parsed.kind === 'takeaway' ? 'takeaway' : 'delivery')
          setView('status')
        }
      }
    } catch {
      // مفيش حاجة محفوظة، عادي
    }

    return () => {
      cancelled = true
    }
  }, [slug])

  useEffect(() => {
    if (!sent) return
    const timer = window.setInterval(() => setNow(Date.now()), 1000)
    return () => window.clearInterval(timer)
  }, [sent])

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
        const result = await menuOrderStatus(sent.id, sent.key)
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

  // أول ما الكاشير يقرر، بنرجّع العميل لشاشة المتابعة عشان يشوف الرد
  const shownResult = useRef('')
  useEffect(() => {
    if (!sent || !status?.status || status.status === 'pending') return
    const key = `${sent.id}:${status.status}`
    if (shownResult.current === key) return
    shownResult.current = key
    setView('status')
  }, [sent, status?.status])

  // لو الطلب خلص، بنمسح المحفوظ
  useEffect(() => {
    if (!slug || !status?.status || status.status === 'pending') return
    try {
      window.sessionStorage.removeItem(STORE_PREFIX + slug)
    } catch {
      // حاجة بسيطة، مش مشكلة
    }
  }, [status?.status, slug])

  const currency = info?.currency ?? 'EGP'
  const responseMinutes = Math.max(1, Number(info?.response_minutes ?? DEFAULT_RESPONSE_MINUTES))
  const mobile = info?.contact_mobile ?? ''
  const landline = info?.contact_landline ?? ''
  const primaryContact = contactLine(mobile, landline)

  const subtotal = useMemo(() => cart.reduce((sum, line) => sum + line.price * line.qty, 0), [cart])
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
        return current.map((line) => (line.key === key ? { ...line, qty: Math.min(MAX_QTY, line.qty + 1) } : line))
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
          service_rate: ratesFor(item, kind).service_rate,
          tax_rate: ratesFor(item, kind).tax_rate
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

  const setLineNote = (key: string, value: string) => {
    setCart((current) => current.map((line) => (line.key === key ? { ...line, note: value.slice(0, 120) } : line)))
  }

  // تغيير نوع الطلب بيغيّر النسب معاه: بنعيد ضبط نسب السلة من المنيو على النوع الجديد
  // بدل ما العميل يشوف نسب الدليفري وهو مختار تيك أواي.
  useEffect(() => {
    const rates = new Map<string, { service_rate: number; tax_rate: number }>()
    for (const category of info?.categories ?? []) {
      for (const item of category.items) {
        const pair = ratesFor(item, kind)
        rates.set(lineKey(item.id, null), pair)
        for (const variant of item.variants) rates.set(lineKey(item.id, variant.id), pair)
      }
    }
    setCart((current) => {
      let changed = false
      const next = current.map((line) => {
        const pair = rates.get(line.key)
        if (!pair) return line
        if (line.service_rate === pair.service_rate && line.tax_rate === pair.tax_rate) return line
        changed = true
        return { ...line, service_rate: pair.service_rate, tax_rate: pair.tax_rate }
      })
      return changed ? next : current
    })
  }, [kind, info])

  const resync = async () => {
    const fresh = await loadMenuOrder(slug)
    if (!fresh.ok) return
    setInfo(fresh)
    const prices = new Map<string, { price: number; name: string; variant: string | null; service_rate: number; tax_rate: number }>()
    for (const category of fresh.categories ?? []) {
      for (const item of category.items) {
        if (!item.available) continue
        const rates = ratesFor(item, kind)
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

  const remember = (record: Sent) => {
    setSendProblem(null)
    setSent(record)
    setStatus({ ok: true, status: 'pending' })
    setView('status')
    // إشارة للبرنامج إن فيه طلب جديد، عشان ياخده على طول بدل ما يستنى دورته.
    sendLiveSignal('order', { kind: 'menu' })
    try {
      window.sessionStorage.setItem(STORE_PREFIX + slug, JSON.stringify(record))
    } catch {
      // المتصفح رافض يخزّن، مش مشكلة
    }
  }

  // بيانات العميل: الاسم والرقم دايمًا، والعنوان للدليفري بس
  const detailsProblem = (): string => {
    if (name.trim().length < 2) return 'اكتب اسمك.'
    // الرقم بيتقبل زي ما العميل بيكتبه: أرقام عربية أو إنجليزية، بمسافات أو شرطات، و+20.
    if (!isPhoneNumber(phone)) return 'اكتب رقم موبايل صح.'
    if (kind === 'delivery' && address.trim().length < 8) return 'الدليفري محتاج عنوان واضح (الشارع ورقم العمارة).'
    return ''
  }

  const send = async () => {
    if (!cart.length || sending) return
    const problem = detailsProblem()
    if (problem) { setNotice(problem); return }
    setSending(true)
    setSendProblem(null)
    setNotice('')

    const attempt = submitMenuOrder({ slug, lines: cart, kind, name, phone, address, note, expectedTotal: total })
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
          kind,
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
      kind,
      sentAt: new Date().toISOString()
    })
  }

  const startAgain = () => {
    setSent(null)
    setStatus(null)
    setNote('')
    setCart([])
    setView('menu')
    try {
      window.sessionStorage.removeItem(STORE_PREFIX + slug)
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

  const categories = info.categories ?? []
  const activeCategoryData = categories[Math.min(activeCategory, Math.max(0, categories.length - 1))]
  const serviceRates = Array.from(new Set(categories.flatMap((category) => category.items.map((item) => ratesFor(item, kind).service_rate)).filter((rate) => rate > 0)))
  const taxRates = Array.from(new Set(categories.flatMap((category) => category.items.map((item) => ratesFor(item, kind).tax_rate)).filter((rate) => rate > 0)))
  const chargeHint = [
    serviceRates.length ? (serviceRates.length === 1 ? `خدمة ${serviceRates[0]}%` : 'خدمة حسب الصنف') : '',
    taxRates.length ? (taxRates.length === 1 ? `ضريبة ${taxRates[0]}%` : 'ضريبة حسب الصنف') : ''
  ].filter(Boolean).join(' + ')

  const state = status?.status ?? (sent ? 'pending' : null)
  const startedAt = sent ? Date.parse(sent.sentAt || '') || Date.parse(status?.created_at || '') || 0 : 0
  // الكاشير ما ردش في المدة: بنقول للعميل يتصل بالمطعم. الطلب لسه بيتابع عادي.
  const noResponse = Boolean(sent) && state === 'pending' && startedAt > 0 && now - startedAt >= responseMinutes * 60_000
  const remaining = sent?.expiresAt ? Math.max(0, Date.parse(sent.expiresAt) - now) : 0
  const mm = Math.floor(remaining / 60_000)
  const ss = Math.floor((remaining % 60_000) / 1000)

  const callCard = (title: string, text: string) => (
    <div className="ord-call" role="status">
      <b>{title}</b>
      <p>{text}</p>
      {primaryContact ? (
        <div className="ord-call-numbers">
          <a className="ord-call-btn" href={`tel:${primaryContact}`}>
            اتصل بالمطعم · {primaryContact}
          </a>
          {mobile && landline ? <small>أو الأرضي: {landline}</small> : null}
        </div>
      ) : (
        <small>المطعم لسه ما حطّش رقم للتواصل في إدارة المنيو.</small>
      )}
    </div>
  )

  const kindSwitch = (
    <div className="ord-kind" role="group" aria-label="نوع الطلب">
      {(['delivery', 'takeaway'] as MenuOrderKind[]).map((option) => (
        <button
          key={option}
          type="button"
          className={kind === option ? 'active' : ''}
          onClick={() => setKind(option)}
        >
          {KIND_LABEL[option]}
        </button>
      ))}
    </div>
  )

  if (view === 'status' && sent) {
    const readyLeft = status?.ready_left_minutes ?? (status?.ready_at ? Math.max(0, Math.ceil((Date.parse(status.ready_at) - now) / 60_000)) : null)
    return (
      <div className="menu-page">
        <header className="menu-head">
          <h1 className="menu-title">{info.shop_name}</h1>
          <p className="menu-branch">{KIND_LABEL[sent.kind]} · {info.branch_name}</p>
        </header>

        <main className="menu-shell">
          <div className="ord-state">
            {state === 'pending' ? (
              <>
                <div className={`ord-badge ${noResponse ? 'no' : 'wait'}`}>{noResponse ? 'مافيش رد' : 'مستني التأكيد'}</div>
                <h2 className="ord-title">{noResponse ? 'الطلب لسه ما اتأكدش' : 'طلبك وصل للمطعم'}</h2>
                <p className="ord-sub">
                  {noResponse
                    ? `محدش رد على طلبك خلال ${responseMinutes} دقايق. اتصل بالمطعم يتأكد من الطلب.`
                    : 'بنستنى المطعم يأكد الطلب، والشاشة دي هتتحدث لوحدها.'}
                </p>
                {noResponse ? callCard('اتصل بالمطعم', 'قول اسمك ورقمك للمطعم، وهو يشوف طلبك.') : null}
                <p className="ord-total">{money(sent.total, currency)}</p>
                {remaining > 0 ? (
                  <p className="ord-sub">باقي {mm}:{String(ss).padStart(2, '0')} على ما يقفل وقت الطلب.</p>
                ) : (
                  <p className="ord-sub">الوقت خلص، بنتأكد من الحالة…</p>
                )}
                {!noResponse ? <p className="ord-call-note">لو المطعم ما ردش، الشاشة هتقولك تتصل بيه.</p> : null}
              </>
            ) : null}

            {state === 'accepted' ? (
              <>
                <div className="ord-badge ok">تم التأكيد</div>
                <h2 className="ord-title">تم تأكيد طلبك</h2>
                {typeof readyLeft === 'number' && readyLeft > 0 ? (
                  <p className="ord-ready">طلبك جاهز خلال {readyLeft} دقيقة</p>
                ) : (
                  <p className="ord-ready">طلبك جاهز</p>
                )}
                {status?.ready_at ? <p className="ord-sub">وقت الجاهزية {clockOf(status.ready_at)}</p> : null}
                <p className="ord-sub">
                  {sent.kind === 'delivery' ? 'الطلب جاي لك على العنوان اللي كتبته.' : 'تعالى خد الطلب من المطعم في الوقت ده.'}
                </p>
                {status?.app_order_no ? <p className="ord-no">رقم الفاتورة عند الكاشير: {status.app_order_no}</p> : null}
                {sent.kind === 'delivery' ? (
                  <p className="ord-sub">رسوم التوصيل بيحددها المطعم وقت التسليم، ومش محسوبة في الإجمالي اللي فوق.</p>
                ) : null}
                <p className="ord-total">{money(Number(status?.total ?? sent.total), currency)}</p>
                {primaryContact ? <p className="ord-call-note">لأي تعديل: {primaryContact}</p> : null}
                <button type="button" className="primary-btn" onClick={startAgain}>
                  طلب جديد
                </button>
              </>
            ) : null}

            {state === 'refused' ? (
              <>
                <div className="ord-badge no">ما اتقبلش</div>
                <h2 className="ord-title">الطلب ما اتقبلش</h2>
                <p className="ord-sub">{refusalText(status?.refuse_code)}</p>
                {primaryContact ? callCard('اتصل بالمطعم', 'لو تحب تعرف السبب أو تطلب حاجة تانية.') : null}
                <button type="button" className="primary-btn" onClick={startAgain}>
                  طلب جديد
                </button>
              </>
            ) : null}

            {state === 'expired' ? (
              <>
                <div className="ord-badge no">محدش رد</div>
                <h2 className="ord-title">الطلب خلص وقته</h2>
                <p className="ord-sub">
                  المطعم ما ردش على الطلب في الوقت المحدد، فبقى لاغي. اتصل بالمطعم يتأكد من الطلب قبل ما تبعته تاني.
                </p>
                {callCard('اتصل بالمطعم', 'قول اسمك ورقمك للمطعم يتأكد من طلبك.')}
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
          <span>{KIND_LABEL[sent.kind]}</span>
        </footer>
      </div>
    )
  }

  if (view === 'cart') {
    return (
      <div className="menu-page">
        <header className="menu-head">
          <h1 className="menu-title">طلبك</h1>
          <p className="menu-branch">{KIND_LABEL[kind]} · {info.branch_name}</p>
        </header>

        <main className="menu-shell">
          {cart.length ? (
            <div className="menu-cat">
              {kindSwitch}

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

              <div className="ord-customer">
                <label className="ord-field">
                  الاسم
                  <input value={name} onChange={(event) => setName(event.target.value.slice(0, 80))} placeholder="اسمك" />
                </label>
                <label className="ord-field">
                  رقم الموبايل
                  <input
                    value={phone}
                    onChange={(event) => setPhone(event.target.value.slice(0, 20))}
                    placeholder="01xxxxxxxxx"
                    inputMode="tel"
                    dir="ltr"
                  />
                </label>
                {kind === 'delivery' ? (
                  <label className="ord-field">
                    العنوان
                    <textarea
                      value={address}
                      onChange={(event) => setAddress(event.target.value.slice(0, 300))}
                      rows={2}
                      placeholder="الشارع، رقم العمارة، الدور، علامة مميزة"
                    />
                  </label>
                ) : null}
              </div>

              <label className="field ord-note">
                ملاحظة على الطلب (اختياري)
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

              {/* الطلب ماوصلش (النت فاصل أو السيرفر مش راد): العميل بيلاقي رقم المطعم جاهز
                  يتصل بيه، مش كلام بس. نفس اللي بيحصل لما المطعم ما يردش في 5 دقايق. */}
              {sendProblem ? callCard('اتصل بالمطعم', 'قول اسمك ورقمك للمطعم، وهو يشوف طلبك ويأكده معاك.') : null}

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
              {kind === 'delivery' ? (
                <div className="ord-sum ord-sum-line ord-fee-line">
                  <span>رسوم التوصيل</span>
                  <b>بيحددها المطعم</b>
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
        <p className="menu-branch">{info.branch_name}</p>
        {info.note ? <p className="menu-note">{info.note}</p> : null}
        {chargeHint ? <p className="menu-note ord-charge-hint">{chargeHint} بتتضاف على إجمالي الطلب.</p> : null}
        <p className="menu-note ord-kind-hint">اطلب دليفري أو تيك أواي من هنا.</p>
        {kind === 'delivery' ? (
          <p className="menu-note ord-fee-hint">طلبات الدليفري عليها رسوم توصيل بيحددها المطعم وقت التسليم، وبتتضاف على إجمالي الطلب.</p>
        ) : null}
        {kindSwitch}
      </header>

      {sent && state === 'pending' ? (
        <div className="ord-live ord-live-top">
          <span>فيه طلب لسه مستني التأكيد</span>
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
                const inCart = cart.filter((line) => line.item_id === item.id).reduce((sum, line) => sum + line.qty, 0)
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
        <span>{primaryContact ? primaryContact : 'الطلب بيتبعت للمطعم ويتأكد قبل ما يتعمل'}</span>
      </footer>
    </div>
  )
}
