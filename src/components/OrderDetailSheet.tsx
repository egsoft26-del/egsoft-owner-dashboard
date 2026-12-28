import { useEffect, useMemo, useState } from 'react'
import type { CurrencyCode, ReturnRecord } from '../data/types'
import {
  canLoadOrderDetail,
  loadOrderDetail,
  peekOrderDetail,
  type OrderDetail,
  type OrderDetailInput,
  type OrderDetailProgress,
  type OrderDetailResult
} from '../lib/orderDetail'
import { currencySymbol, formatAmount, orderKindLabel, paymentLabel, timeLabel } from '../lib/format'
import { CloseIcon } from './icons'

// ورقة تفاصيل الأوردر الملغي: عرض بس. مفيش تعديل ومفيش إرجاع — الأوردر ملغي خلاص.
//
// الشاشة بتفتح فورًا باللي الموقع عارفه من الملخص: رقم الفاتورة والقيمة والسبب
// واللي ألغاه ووقته. الأصناف والعميل والحساب عند جهاز المطعم بس، فمكانهم بيتعرض
// هيكل فاضي وبيتملى لما الرد يوصل. الشاشة عمرها ما بتستنى الجهاز عشان تفتح.
export function OrderDetailSheet({
  record,
  branchName,
  currency,
  onClose
}: {
  record: ReturnRecord
  branchName: string
  currency: CurrencyCode
  onClose: () => void
}) {
  const input = useMemo<OrderDetailInput>(
    () => ({
      branchId: record.branchId ?? '',
      invoiceRef: record.reference,
      businessDate: record.date ?? ''
    }),
    [record.branchId, record.reference, record.date]
  )

  const [result, setResult] = useState<OrderDetailResult | null>(() => peekOrderDetail(input))
  const [progress, setProgress] = useState<OrderDetailProgress | null>(null)
  const [attempt, setAttempt] = useState(0)

  useEffect(() => {
    let alive = true
    const cached = attempt === 0 ? peekOrderDetail(input) : null
    if (cached) {
      setResult(cached)
      setProgress(null)
      return () => {
        alive = false
      }
    }
    setResult(null)
    setProgress({ phase: 'asking', elapsedMs: 0, attempt: 0 })
    if (!record.branchId || !record.date) {
      setResult({ state: 'error', message: 'مش عارفين الأوردر ده تابع لأنهي فرع أو يوم.' })
      return () => {
        alive = false
      }
    }
    if (!canLoadOrderDetail()) {
      setResult({
        state: 'error',
        message: 'الأصناف وبيانات العميل بيتجابوا من جهاز المطعم، وده محتاج دخول بحساب المطعم (اسم المستخدم أو كود الفرع).'
      })
      return () => {
        alive = false
      }
    }
    void loadOrderDetail(input, {
      alive: () => alive,
      onProgress: (next) => {
        if (alive) setProgress(next)
      },
      force: attempt > 0
    }).then((next) => {
      if (!alive) return
      setResult(next)
      setProgress(null)
    })
    return () => {
      alive = false
    }
  }, [input, attempt, record.branchId, record.date])

  const retry = () => setAttempt((value) => value + 1)
  const order = result?.state === 'ready' ? result.order : null

  return (
    <div className="sheet-backdrop" role="dialog" aria-modal="true" aria-label="تفاصيل الأوردر الملغي" onClick={onClose}>
      <div className="sheet" onClick={(event) => event.stopPropagation()}>
        <div className="sheet-head">
          <h3>أوردر ملغي · {record.reference}</h3>
          <button type="button" className="iconbtn" onClick={onClose} aria-label="إغلاق">
            <CloseIcon />
          </button>
        </div>
        <div className="sheet-body">
          <CancelCard record={record} order={order} branchName={branchName} currency={currency} />

          {order ? (
            <OrderBody order={order} currency={currency} />
          ) : result?.state === 'missing' ? (
            <div className="od-note">
              <b>الأصناف والعميل مش متاحين خلاص.</b>
              <span>
                الفترة بتاعته اتقفلت وداتاها اتمسحت من جهاز المطعم، فمفيش تفاصيل تتجاب.
                {result.note ? ` (${result.note})` : ''}
              </span>
            </div>
          ) : result?.state === 'timeout' ? (
            <div className="od-note">
              <b>جهاز المطعم ما ردّش.</b>
              <span>الأصناف والعميل عند الجهاز بس، والجهاز مش بيرد دلوقتي. جرّب تاني لما البرنامج يكون فاتح على الجهاز.</span>
              <button type="button" className="od-retry" onClick={retry}>جرّب تاني</button>
            </div>
          ) : result?.state === 'error' ? (
            <div className="od-note">
              <b>الأصناف والعميل ماجاتوش.</b>
              <span>{result.message}</span>
              <button type="button" className="od-retry" onClick={retry}>جرّب تاني</button>
            </div>
          ) : (
            <PendingDetail progress={progress} />
          )}
        </div>
      </div>
    </div>
  )
}

/** اللي الموقع عارفه من الملخص، ظاهر من أول لحظة. بيتملى من رد الجهاز لو الرد أدق. */
function CancelCard({
  record,
  order,
  branchName,
  currency
}: {
  record: ReturnRecord
  order: OrderDetail | null
  branchName: string
  currency: CurrencyCode
}) {
  const code = (order?.currency || currency) as CurrencyCode
  const amount = order ? order.totals.total : record.amount
  const reason = order?.cancelReason || record.reason
  const by = order?.cancelledBy || record.by
  const at = order?.cancelledAt || record.at
  return (
    <div className="od-known">
      <div className="od-known-top">
        <span className="od-known-label">قيمة الأوردر</span>
        <b className="od-known-amount">
          {formatAmount(amount)} <span>{currencySymbol(code)}</span>
        </b>
      </div>
      <Row label="سبب الإلغاء" value={reason || 'من غير سبب مكتوب'} />
      <Row label="اللي ألغاه" value={by || 'غير مسجل'} />
      <Row label="وقت الإلغاء" value={at ? timeLabel(at) : '—'} />
      {branchName ? <Row label="الفرع" value={branchName} /> : null}
    </div>
  )
}

/** مكان الأصناف والعميل قبل ما الجهاز يرد: نفس مقاسات المحتوى الحقيقي، من غير كلام. */
function PendingDetail({ progress }: { progress: OrderDetailProgress | null }) {
  const elapsed = progress?.elapsedMs ?? 0
  const seconds = Math.floor(elapsed / 1000)
  const status =
    elapsed < 6000
      ? 'بنسأل جهاز المطعم عن الأصناف والعميل…'
      : 'الجهاز لسه بيرد… الشاشة هتتملى لوحدها أول ما يوصل.'
  return (
    <div className="od-pending" aria-busy="true">
      <div className="od-status">
        <span className="od-dot" />
        <span>{status}</span>
        {seconds >= 3 ? <em>{formatAmount(seconds)} ث</em> : null}
      </div>
      <div className="od-skel-sec">
        <div className="od-skel-line" style={{ width: '38%' }} />
        <div className="od-skel-line" style={{ width: '72%' }} />
        <div className="od-skel-line" style={{ width: '58%' }} />
      </div>
      <div className="od-skel-sec">
        <div className="od-skel-line" style={{ width: '30%' }} />
        <div className="od-skel-line" style={{ width: '64%' }} />
        <div className="od-skel-line" style={{ width: '46%' }} />
      </div>
    </div>
  )
}

function OrderBody({ order, currency }: { order: OrderDetail; currency: CurrencyCode }) {
  const code = (order.currency || currency) as CurrencyCode
  const symbol = currencySymbol(code)
  const money = (value: number) => `${formatAmount(value, true)} ${symbol}`
  // الصالة بس ليها مكان بيتكتب (الطاولة). الدليفري والتيك أواي نوعهم ظاهر في الشارة فوق.
  const where = order.kind === 'dine_in' ? order.tableLabel : ''
  return (
    <div className="od">
      <div className="od-top">
        <span className="od-tag">{orderKindLabel(order.kind)}</span>
        {where ? <span className="od-sub">{where}</span> : null}
        <span className="od-cancel">ملغي</span>
      </div>

      <section className="od-sec">
        <h4>الأوردر</h4>
        <Row label="رقم الفاتورة" value={order.invoiceNumber || '—'} ltr />
        <Row label="رقم الأوردر" value={order.orderNumber || '—'} ltr />
        <Row label="الكاشير" value={order.cashier || 'غير مسجل'} />
        <Row label="اتفتح" value={order.createdAt ? timeLabel(order.createdAt) : '—'} />
      </section>

      {order.customerName || order.customerPhone || order.customerAddress ? (
        <section className="od-sec">
          <h4>العميل</h4>
          {order.customerName ? <Row label="الاسم" value={order.customerName} /> : null}
          {order.customerPhone ? <Row label="التليفون" value={order.customerPhone} ltr /> : null}
          {order.customerAddress ? <Row label="العنوان" value={order.customerAddress} /> : null}
        </section>
      ) : null}

      <section className="od-sec">
        <h4>الأصناف · {formatAmount(order.items.length)} سطر</h4>
        {order.items.length ? (
          order.items.map((item, index) => (
            <div className="od-line" key={`${item.name}-${index}`}>
              <div className="od-line-top">
                <b>
                  {item.name}
                  {item.variant ? <span className="od-var"> · {item.variant}</span> : null}
                </b>
                <span className="od-line-total">{money(item.lineTotal)}</span>
              </div>
              <div className="od-line-meta">
                {formatAmount(item.qty, true)} × {money(item.unitPrice)}
                {item.note ? <span className="od-note-inline"> · {item.note}</span> : null}
              </div>
            </div>
          ))
        ) : (
          <div className="od-empty">مفيش أصناف مسجلة على الأوردر.</div>
        )}
      </section>

      <section className="od-sec">
        <h4>الحساب</h4>
        <Row label="المجموع" value={money(order.totals.subtotal)} />
        {order.totals.discount ? <Row label="الخصم" value={`− ${money(order.totals.discount)}`} /> : null}
        {order.totals.service ? <Row label="الخدمة" value={money(order.totals.service)} /> : null}
        {order.totals.tax ? <Row label="الضريبة" value={money(order.totals.tax)} /> : null}
        {order.totals.delivery ? <Row label="الدليفري" value={money(order.totals.delivery)} /> : null}
        {order.totals.wifi ? <Row label="الواي فاي" value={money(order.totals.wifi)} /> : null}
        <Row label="الإجمالي" value={money(order.totals.total)} strong />
        {order.totals.paid ? <Row label="المدفوع" value={money(order.totals.paid)} /> : null}
      </section>

      {order.payments.length ? (
        <section className="od-sec">
          <h4>الدفع</h4>
          {order.payments.map((payment, index) => (
            <Row key={`${payment.method}-${index}`} label={paymentLabel(payment.method)} value={money(payment.amount)} />
          ))}
        </section>
      ) : null}

      <div className="od-foot">العرض للقراءة بس. الأوردر ملغي ومش بيترجع من هنا.</div>
    </div>
  )
}

function Row({ label, value, ltr, strong }: { label: string; value: string; ltr?: boolean; strong?: boolean }) {
  return (
    <div className={`od-row${strong ? ' strong' : ''}`}>
      <span>{label}</span>
      <b dir={ltr ? 'ltr' : undefined}>{value}</b>
    </div>
  )
}
