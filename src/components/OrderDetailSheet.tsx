import { useCallback, useEffect, useState } from 'react'
import type { CurrencyCode, ReturnRecord } from '../data/types'
import { canLoadOrderDetail, loadOrderDetail, type OrderDetail, type OrderDetailResult } from '../lib/orderDetail'
import { currencySymbol, formatAmount, timeLabel } from '../lib/format'
import { CloseIcon } from './icons'

// ورقة تفاصيل الأوردر الملغي: عرض بس. مفيش تعديل ومفيش إرجاع — الأوردر ملغي خلاص،
// واللي بيتعرض هو اللي اتسجل في جهاز المطعم وقت الإلغاء.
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
  const [result, setResult] = useState<OrderDetailResult | null>(null)
  const [attempt, setAttempt] = useState(0)

  const run = useCallback(() => {
    let alive = true
    setResult(null)
    if (!record.branchId || !record.date) {
      setResult({ state: 'error', message: 'مش عارفين الأوردر ده تابع لأنهي فرع أو يوم.' })
      return () => { alive = false }
    }
    if (!canLoadOrderDetail()) {
      setResult({ state: 'error', message: 'تفاصيل الأوردر بتتجاب من جهاز المطعم، وده محتاج دخول بحساب المطعم (اسم المستخدم أو كود الفرع).' })
      return () => { alive = false }
    }
    void loadOrderDetail(
      { branchId: record.branchId, invoiceRef: record.reference, businessDate: record.date },
      { alive: () => alive }
    ).then((next) => { if (alive) setResult(next) })
    return () => { alive = false }
  }, [record.branchId, record.date, record.reference, attempt])

  useEffect(run, [run])

  const retry = () => setAttempt((value) => value + 1)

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
          {result === null ? (
            <div className="od-wait">
              <span className="od-dot" />
              بنجيب تفاصيل الأوردر من جهاز المطعم…
            </div>
          ) : result.state === 'ready' ? (
            <OrderBody order={result.order} branchName={branchName} currency={currency} />
          ) : result.state === 'missing' ? (
            <div className="od-note">
              <b>الأوردر ده مش متاح خلاص.</b>
              <span>
                الفترة بتاعته اتقفلت وداتاها اتمسحت من جهاز المطعم، فمفيش تفاصيل تتجاب.
                {result.note ? ` (${result.note})` : ''}
              </span>
            </div>
          ) : result.state === 'timeout' ? (
            <div className="od-note">
              <b>جهاز المطعم ما ردّش.</b>
              <span>الطلب وصل، بس الجهاز مش فاتح دلوقتي أو النت عنده واقف. جرّب تاني بعد شوية.</span>
              <button type="button" className="od-retry" onClick={retry}>جرّب تاني</button>
            </div>
          ) : (
            <div className="od-note">
              <b>التفاصيل ماجاتش.</b>
              <span>{result.message}</span>
              <button type="button" className="od-retry" onClick={retry}>جرّب تاني</button>
            </div>
          )}
        </div>
      </div>
    </div>
  )
}

function OrderBody({ order, branchName, currency }: { order: OrderDetail; branchName: string; currency: CurrencyCode }) {
  const code = (order.currency || currency) as CurrencyCode
  const symbol = currencySymbol(code)
  const money = (value: number) => `${formatAmount(value, true)} ${symbol}`
  // الصالة بس ليها مكان بيتكتب (الطاولة). الدليفري والتيك أواي نوعهم ظاهر في الشارة فوق.
  const where = order.kind === 'dine_in' ? order.tableLabel : ''
  return (
    <div className="od">
      <div className="od-top">
        <span className="od-tag">{order.kindLabel}</span>
        {where ? <span className="od-sub">{where}</span> : null}
        <span className="od-sub">{branchName}</span>
        <span className="od-cancel">ملغي</span>
      </div>

      <section className="od-sec">
        <h4>الأوردر</h4>
        <Row label="رقم الفاتورة" value={order.invoiceNumber || '—'} ltr />
        <Row label="رقم الأوردر" value={order.orderNumber || '—'} ltr />
        <Row label="الكاشير" value={order.cashier || 'غير مسجل'} />
        <Row label="اتفتح" value={order.createdAt ? timeLabel(order.createdAt) : '—'} />
        <Row label="اتلغى" value={order.cancelledAt ? timeLabel(order.cancelledAt) : 'غير مسجل'} />
        <Row label="اللي ألغاه" value={order.cancelledBy || 'غير مسجل'} />
        <Row label="سبب الإلغاء" value={order.cancelReason || 'من غير سبب مكتوب'} />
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
            <Row key={`${payment.method}-${index}`} label={payment.label} value={money(payment.amount)} />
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
