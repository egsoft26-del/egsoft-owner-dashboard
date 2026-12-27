import { useEffect, useMemo, useRef, useState } from 'react'
import { money } from '../lib/menu'
import {
  loadTable,
  orderStatus,
  submitOrder,
  tableTokenFromHash,
  type CartLine,
  type OrderCategory,
  type OrderItem,
  type OrderStatus,
  type TableInfo
} from '../lib/order'

const STORE_PREFIX = 'egsoft-table-order:'
const MAX_QTY = 20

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

interface Sent {
  id: string
  key: string
  total: number
  expiresAt: string
  label: string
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
  const [sent, setSent] = useState<Sent | null>(null)
  const [status, setStatus] = useState<OrderStatus | null>(null)
  const [now, setNow] = useState(Date.now())
  const resumed = useRef(false)
  const expiryChecked = useRef(false)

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
    })

    try {
      const saved = window.sessionStorage.getItem(STORE_PREFIX + token)
      if (saved) {
        const parsed = JSON.parse(saved) as Sent
        if (parsed?.id && parsed?.key) {
          resumed.current = true
          setSent(parsed)
          setView('status')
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

  // متابعة الطلب: كل 3 ثواني أول نص دقيقة، وبعدها كل 5، وبنقف لما الحالة تبقى نهائية
  useEffect(() => {
    if (!sent) return
    if (status?.status && status.status !== 'pending') return
    let stopped = false
    let timer = 0
    const started = Date.now()

    const tick = async () => {
      const result = await orderStatus(sent.id, sent.key)
      if (stopped) return
      if (result.ok && result.status) setStatus(result)
      if (result.ok && result.status && result.status !== 'pending') return
      const wait = Date.now() - started < 30_000 ? 3000 : 5000
      timer = window.setTimeout(() => void tick(), wait)
    }

    timer = window.setTimeout(() => void tick(), 2000)
    return () => {
      stopped = true
      window.clearTimeout(timer)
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

  // لو الطلب خلص، بنمسح المحفوظ
  useEffect(() => {
    if (!token || !status?.status || status.status === 'pending') return
    try {
      window.sessionStorage.removeItem(STORE_PREFIX + token)
    } catch {
      // حاجة بسيطة، مش مشكلة
    }
  }, [status?.status, token])

  const currency = info?.currency ?? 'EGP'
  const total = useMemo(() => cart.reduce((sum, line) => sum + line.price * line.qty, 0), [cart])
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
          qty: 1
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

  // بنعيد ضبط السلة على المنيو الجديد: الأسعار بتتحدّث، والأصناف اللي خلصت بتتشال
  const resync = async () => {
    const fresh = await loadTable(token)
    if (!fresh.ok) return
    setInfo(fresh)
    const prices = new Map<string, { price: number; name: string; variant: string | null }>()
    for (const category of fresh.categories ?? []) {
      for (const item of category.items) {
        if (!item.available) continue
        prices.set(lineKey(item.id, null), { price: item.price, name: item.name, variant: null })
        for (const variant of item.variants) {
          if (!variant.available) continue
          prices.set(lineKey(item.id, variant.id), { price: variant.price, name: item.name, variant: variant.name })
        }
      }
    }
    setCart((current) =>
      current.flatMap((line) => {
        const fresh2 = prices.get(line.key)
        if (!fresh2) return []
        return [{ ...line, price: fresh2.price, name: fresh2.name, variant_name: fresh2.variant }]
      })
    )
  }

  const send = async () => {
    if (!cart.length || sending) return
    setSending(true)
    setError('')
    setNotice('')
    const result = await submitOrder(token, cart, note, total)
    setSending(false)

    if (!result.ok) {
      if (result.price_changed) {
        await resync()
        setNotice(result.error ?? 'الأسعار اتغيّرت. راجع الطلب وجرّب تاني.')
        return
      }
      setError(result.error ?? 'الطلب مابعتش. جرّب تاني.')
      return
    }

    const record: Sent = {
      id: String(result.order_id),
      key: String(result.client_key),
      total: Number(result.total ?? total),
      expiresAt: String(result.expires_at ?? ''),
      label: String(result.table_label ?? info?.table_label ?? '')
    }
    setSent(record)
    setStatus({ ok: true, status: 'pending' })
    setView('status')
    try {
      window.sessionStorage.setItem(STORE_PREFIX + token, JSON.stringify(record))
    } catch {
      // المتصفح رافض يخزّن، مش مشكلة
    }
  }

  const startAgain = () => {
    setSent(null)
    setStatus(null)
    setNote('')
    setCart([])
    setView('menu')
    try {
      window.sessionStorage.removeItem(STORE_PREFIX + token)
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
  const remaining = sent?.expiresAt ? Math.max(0, new Date(sent.expiresAt).getTime() - now) : 0
  const mm = Math.floor(remaining / 60000)
  const ss = Math.floor((remaining % 60000) / 1000)
  const state = status?.status ?? (sent ? 'pending' : null)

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
                <div className="ord-badge wait">مستني التأكيد</div>
                <h2 className="ord-title">طلبك وصل</h2>
                <p className="ord-sub">الكاشير بيراجع الطلب، والشاشة دي هتتحدث لوحدها.</p>
                <p className="ord-total">{money(sent.total, currency)}</p>
                {remaining > 0 ? (
                  <p className="ord-sub">
                    باقي {mm}:{String(ss).padStart(2, '0')}
                  </p>
                ) : (
                  <p className="ord-sub">الوقت خلص، بنتأكد من الحالة…</p>
                )}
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
                  طلب جديد
                </button>
              </>
            ) : null}

            {state === 'refused' ? (
              <>
                <div className="ord-badge no">ما اتقبلش</div>
                <h2 className="ord-title">الطلب ما اتقبلش</h2>
                <p className="ord-sub">{refusalText(status?.refuse_code)}</p>
                <button type="button" className="primary-btn" onClick={startAgain}>
                  طلب جديد
                </button>
              </>
            ) : null}

            {state === 'expired' ? (
              <>
                <div className="ord-badge no">خلص وقته</div>
                <h2 className="ord-title">الطلب خلص وقته</h2>
                <p className="ord-sub">
                  الطلب ما اتأكدش في الخمس دقايق، فبقى لاغي. كلّم الكاشير لو لسه عايزه، أو ابعته تاني.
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
              {error ? <div className="notice warn">{error}</div> : null}

              <div className="ord-sum">
                <span>الإجمالي</span>
                <b>{money(total, currency)}</b>
              </div>

              <button className="primary-btn" type="button" onClick={() => void send()} disabled={sending}>
                {sending ? 'بنبعت الطلب…' : 'إرسال الطلب'}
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
      </header>

      <nav className="menu-tabs" aria-label="أقسام المنيو">
        {categories.map((category) => (
          <a key={category.name} href={`#cat-${encodeURIComponent(category.name)}`}>
            {category.name}
          </a>
        ))}
      </nav>

      <main className="menu-shell ord-shell">
        {categories.map((category) => (
          <section className="menu-cat" key={category.name} id={`cat-${encodeURIComponent(category.name)}`}>
            <h2>{category.name}</h2>
            {category.description ? <p className="menu-cat-note">{category.description}</p> : null}
            <ul>
              {category.items.map((item) => {
                const inCart = cart
                  .filter((line) => line.item_id === item.id)
                  .reduce((sum, line) => sum + line.qty, 0)
                return (
                  <li key={item.id} className={item.available ? '' : 'off'}>
                    <div className="mi-top">
                      <span className="mi-name">{item.name}</span>
                      <span className="mi-price">{money(item.price, currency)}</span>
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
        ))}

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
