import { dayTotals, mergeExpenses } from '../lib/aggregate'
import { currencySymbol, formatAmount, formatMoney, shortDayLabel } from '../lib/format'
import { Card, CardHead, CurrencySwitch, Empty, Hero, KeyValue } from '../components/ui'
import type { ScreenProps } from './shared'

export function ExpensesScreen(props: ScreenProps) {
  const { days, currency, isToday, date } = props
  const totals = dayTotals(days)
  const expenses = mergeExpenses(days)
  const net = totals.sales - totals.expenseTotal
  const max = Math.max(...expenses.map((line) => line.amount), 1)

  return (
    <div className="stack">
      {props.showCurrencySwitch === false ? null : (
        <CurrencySwitch options={props.currencyOptions} value={currency} onChange={props.onCurrency} />
      )}

      <Hero
        label={isToday ? 'صافي اليوم بعد المصروفات' : `صافي ${shortDayLabel(date)} بعد المصروفات`}
        amount={net}
        currency={currency}
        delta={null}
        foot={`المبيعات ${formatMoney(totals.sales, currency)} − المصروفات ${formatMoney(totals.expenseTotal, currency)}`}
      />

      <Card>
        <CardHead title="مصروفات اليوم" tag={formatMoney(totals.expenseTotal, currency)} />
        {expenses.length ? (
          <>
            {expenses.map((line) => (
              <div className="erow" key={line.category}>
                <div className="it">
                  <div className="top">
                    <span className="n">{line.category}</span>
                    <span className="qty">
                      <b>{formatAmount(line.amount)}</b>
                      <span>{currencySymbol(currency)}</span>
                    </span>
                  </div>
                  <div className="bar">
                    <i style={{ width: `${Math.max(4, Math.round((line.amount / max) * 100))}%` }} />
                  </div>
                </div>
              </div>
            ))}
            <KeyValue label="إجمالي المصروفات" value={formatMoney(totals.expenseTotal, currency)} />
            <KeyValue label="المبيعات" value={formatMoney(totals.sales, currency)} />
            <KeyValue label="الصافي بعد المصروفات" value={formatMoney(net, currency)} tone={net >= 0 ? 'pos' : 'neg'} />
          </>
        ) : props.loadingSections.days ? (
          <p className="muted loadingline">بنحمّل المصروفات…</p>
        ) : (
          <Empty
            text={
              days.length
                ? 'مفيش مصروفات مسجلة لليوم ده.'
                : 'الفرع ما بعتش بيانات اليوم ده لسه، فمفيش مصروفات نعرضها.'
            }
          />
        )}
      </Card>
    </div>
  )
}
