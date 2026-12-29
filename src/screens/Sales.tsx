import { dayTotals, mergeItems, mergePayments, salesSeries } from '../lib/aggregate'
import { formatAmount, formatMoney } from '../lib/format'
import { Card, CardHead, CurrencySwitch, DiscountsCard, KeyValue, PaymentCard, TopItemsCard, TrendCard } from '../components/ui'
import type { ScreenProps } from './shared'

/**
 * المبيعات التفصيلية: كل حاجة هنا مش موجودة في «مبيعات النهاردة».
 * الرقم الكبير وعدد الطلبات بيتقالوا مرة واحدة فوق، فمش بيتكرروا هنا،
 * وقايمة الطلبات ليها قسمها.
 */
export function SalesScreen(props: ScreenProps) {
  const { days, currency } = props
  const totals = dayTotals(days)
  const items = mergeItems(days)
  const payments = mergePayments(days)
  const series = salesSeries(props.trend, currency)
  // مجموع الخصومات على كل صفوف اليوم المختار، ولو الفرع ما بعتش الحقل يفضل null
  const discounts = days.reduce<number | null>((sum, day) => {
    if (day.discounts === null) return sum
    return (sum ?? 0) + day.discounts
  }, null)

  return (
    <div className="stack">
      {props.showCurrencySwitch === false ? null : (
        <CurrencySwitch options={props.currencyOptions} value={currency} onChange={props.onCurrency} />
      )}

      <DiscountsCard discounts={discounts} currency={currency} />

      <Card>
        <CardHead title="متوسط الطلب وعمولة الدليفري" />
        <KeyValue label="متوسط الطلب" value={formatMoney(totals.averageOrder, currency, true)} />
        <KeyValue
          label="عمولة الدليفري"
          value={
            totals.deliveryCommission === null
              ? 'الفرع ما بعتهاش'
              : formatMoney(totals.deliveryCommission, currency)
          }
        />
      </Card>

      {props.loadingSections.trend && !series.length ? (
        <p className="muted loadingline">بنحمّل آخر 7 أيام…</p>
      ) : (
        <TrendCard series={series} currency={currency} title="آخر 7 أيام" />
      )}

      <div className="grid2">
        <TopItemsCard items={items} tag={`${formatAmount(items.length)} صنف`} />
        <div className="col">
          <PaymentCard payments={payments} currency={currency} salesTotal={totals.sales} />
        </div>
      </div>
    </div>
  )
}
