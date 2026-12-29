import { currencySymbol, formatAmount, formatMoney } from '../lib/format'
import type { BranchDay, CurrencyCode } from '../data/types'

/**
 * الطلبات: العدد والإلغاءات وتوزيع اليوم على الساعات.
 * مفيش صف لكل طلب على الموقع (البيانات بتوصل مجمّعة بالساعة)، فالشكل هنا
 * بيورّي إيقاع اليوم مش قايمة فواتير.
 */
export function OrdersSection({
  days,
  currency,
  branchLabel,
  loading = false
}: {
  days: BranchDay[]
  currency: CurrencyCode
  branchLabel: string
  /** ملخص المبيعات لسه بيتحمّل: الأرقام اللي تحت مش أرقام حقيقية لسه */
  loading?: boolean
}) {
  const orders = days.reduce((sum, day) => sum + day.orders, 0)
  const cancelled = days.reduce((sum, day) => sum + day.cancelledOrders, 0)
  const sales = days.reduce((sum, day) => sum + day.sales, 0)
  const average = orders ? sales / orders : 0

  // ساعات اليوم كلها في صف واحد، مجمّعة على الفروع المعروضة
  const byHour = new Map<string, { orders: number; sales: number; sort: number }>()
  for (const day of days) {
    for (const point of day.hours) {
      const current = byHour.get(point.label) ?? { orders: 0, sales: 0, sort: byHour.size }
      byHour.set(point.label, {
        orders: current.orders + point.orders,
        sales: current.sales + point.sales,
        sort: current.sort
      })
    }
  }
  const hours = [...byHour.entries()].map(([label, value]) => ({ label, ...value }))
  const peak = hours.reduce((max, point) => Math.max(max, point.orders), 0)
  const peakLabel = hours.find((point) => point.orders === peak)?.label ?? '—'

  if (loading) {
    return (
      <div className="orders-wrap">
        <p className="muted loadingline">بنحمّل الطلبات…</p>
      </div>
    )
  }

  return (
    <div className="orders-wrap">
      <div className="statgrid">
        <div className="bigstat">
          <span className="k">عدد الطلبات</span>
          <b className="num">{formatAmount(orders)}</b>
          <span className="sub">طلب · {branchLabel}</span>
        </div>
        <div className="bigstat">
          <span className="k">متوسط الطلب</span>
          <b className="num">{formatAmount(average, true)}</b>
          <span className="sub">{currencySymbol(currency)} للطلب</span>
        </div>
        <div className={`bigstat ${cancelled ? 'warn' : ''}`}>
          <span className="k">طلبات ملغية</span>
          <b className="num">{formatAmount(cancelled)}</b>
          <span className="sub">
            {cancelled
              ? formatMoney(
                  days.reduce((sum, day) => sum + day.cancelledAmount, 0),
                  currency
                )
              : 'مفيش إلغاءات'}
          </span>
        </div>
      </div>

      {hours.length ? (
        <div className="hourcard">
          <div className="hourhead">
            <b>الطلبات على مدار اليوم</b>
            <span>
              أعلى ساعة: {peakLabel} · {formatAmount(peak)} طلب
            </span>
          </div>
          {/* رسم صغير بدل قايمة طويلة: عمود لكل ساعة، الارتفاع بعدد الطلبات. */}
          <div className="hourchart" role="img" aria-label={`توزيع الطلبات على ${hours.length} ساعة`}>
            {hours.map((point) => (
              <span
                key={point.label}
                className={`hcol ${point.orders === peak ? 'peak' : ''}`}
                style={{ height: `${peak ? Math.max(6, (point.orders / peak) * 100) : 6}%` }}
                title={`${point.label} · ${formatAmount(point.orders)} طلب · ${formatMoney(point.sales, currency)}`}
              />
            ))}
          </div>
          <div className="hourlegend">
            <span>{hours[0]?.label}</span>
            <span>{hours[hours.length - 1]?.label}</span>
          </div>
        </div>
      ) : loading ? (
        <p className="muted loadingline">بنحمّل الطلبات…</p>
      ) : (
        <p className="muted">مفيش ساعات فيها طلبات في اليوم ده.</p>
      )}
    </div>
  )
}
