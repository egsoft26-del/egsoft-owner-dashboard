import { dayTotals, mergeItems, mergePayments } from '../lib/aggregate'
import { formatAmount, formatMoney } from '../lib/format'
import { CurrencySwitch, OrdersCard, PaymentCard, SalesHero, TopItemsCard } from '../components/ui'
import type { ScreenProps } from './shared'

export function SalesScreen(props: ScreenProps) {
  const { days, currency, isToday } = props
  const totals = dayTotals(days)
  const items = mergeItems(days)
  const payments = mergePayments(days)
  const orders = days
    .flatMap((day) => day.recentOrders)
    .sort((a, b) => (a.at < b.at ? 1 : -1))
    .slice(0, 14)

  return (
    <div className="stack">
      {props.showCurrencySwitch === false ? null : (
        <CurrencySwitch options={props.currencyOptions} value={currency} onChange={props.onCurrency} />
      )}

      <SalesHero
        label={isToday ? 'مبيعات اليوم' : 'مبيعات اليوم المختار'}
        billed={totals.sales}
        collected={totals.collected}
        commission={totals.deliveryCommission}
        currency={currency}
        delta={null}
        foot={`${formatAmount(totals.orders)} طلب · متوسط ${formatMoney(totals.averageOrder, currency, true)}`}
      />

      <div className="grid2">
        <TopItemsCard items={items} tag={`${formatAmount(items.length)} صنف · ${formatAmount(totals.orders)} طلب`} />
        <div className="col">
          <PaymentCard payments={payments} currency={currency} />
          {props.hasOrderRows ? <OrdersCard orders={orders.slice(0, 8)} currency={currency} /> : null}
        </div>
      </div>
    </div>
  )
}
