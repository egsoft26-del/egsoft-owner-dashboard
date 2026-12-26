import { dayTotals, mergeReturns } from '../lib/aggregate'
import { formatAmount, formatMoney, timeLabel } from '../lib/format'
import { Card, CardHead, CurrencySwitch, Empty, SumStrip } from '../components/ui'
import type { ScreenProps } from './shared'

export function ReturnsScreen(props: ScreenProps) {
  const { days, currency } = props
  const totals = dayTotals(days)
  const returns = mergeReturns(days)
  const amount = returns.reduce((sum, record) => sum + record.amount, 0)
  const cancelled = returns.filter((record) => record.kind === 'cancel').length
  const refunded = returns.length - cancelled
  const share = totals.sales ? (amount / totals.sales) * 100 : 0

  return (
    <div className="stack">
      <CurrencySwitch options={props.currencyOptions} value={currency} onChange={props.onCurrency} />

      <SumStrip
        label="إجمالي الملغي والمرتجع"
        value={formatMoney(amount, currency)}
        barPercent={share}
        tone="low"
        foot={`${formatAmount(returns.length)} حالة · ${Math.round(share)}% من مبيعات اليوم · ملغي ${cancelled} · مرتجع ${refunded}`}
      />

      <Card>
        <CardHead title="الحالات" tag={`${returns.length} حالة`} />
        {returns.length ? (
          returns.map((record) => (
            <div className="rrow" key={record.id}>
              <div className="it">
                <div className="top">
                  <span className="no">{record.reference}</span>
                  <span className={`kind ${record.kind === 'cancel' ? 'cancel' : 'refund'}`}>
                    {record.kind === 'cancel' ? 'ملغي' : 'مرتجع'}
                  </span>
                </div>
                <div className="m">{record.reason}</div>
                <div className="by">
                  {record.by ? `${record.by} · ` : ''}
                  {timeLabel(record.at)}
                </div>
              </div>
              <div className="amt">
                {formatAmount(record.amount)}
                <span>{currency === 'EGP' ? 'ج.م' : 'ر.س'}</span>
              </div>
            </div>
          ))
        ) : (
          <Empty text="مفيش إلغاءات أو مرتجعات في اليوم ده." />
        )}
      </Card>
    </div>
  )
}
