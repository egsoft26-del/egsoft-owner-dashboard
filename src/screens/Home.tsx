import { dayTotals, growth, previousDaySales } from '../lib/aggregate'
import { currencySymbol, formatAmount, formatMoney, localDayKey, shortDayLabel, timeLabel } from '../lib/format'
import { BranchStatusStrip, Card, CardHead, Empty, KeyValue, StatCard } from '../components/ui'
import type { ScreenProps } from './shared'

/**
 * مبيعات اليوم: رقم واحد كبير هو المسجّل، وجنبه المحصّل، وتحته الفرق عن أمس.
 * مفيش حاجة تانية هنا: التفاصيل في «الطلبات» و«المبيعات التفصيلية».
 */
export function HomeScreen(props: ScreenProps) {
  const { days, currency, date } = props
  const totals = dayTotals(days)
  // المشتريات: لو أي فرع ما بعتش مشترياته، الإجمالي يبقى «غير متاح» مش صفر.
  const purchasesKnown = days.length > 0 && days.every((day) => day.purchases)
  const purchases = days.reduce(
    (sum, day) => ({
      raw: sum.raw + (day.purchases?.raw ?? 0),
      other: sum.other + (day.purchases?.other ?? 0),
      total: sum.total + (day.purchases?.total ?? 0)
    }),
    { raw: 0, other: 0, total: 0 }
  )
  // صافي الدرج = المحصل نقدي − المشتريات المدفوعة من الدرج.
  const cashCollected = days.reduce(
    (sum, day) => sum + day.payments.filter((payment) => payment.method === 'cash').reduce((inner, payment) => inner + payment.amount, 0),
    0
  )
  const cashOutKnown = purchasesKnown && days.every((day) => day.purchases?.cashTotal !== null && day.purchases?.cashTotal !== undefined)
  const cashPurchases = days.reduce((sum, day) => sum + (day.purchases?.cashTotal ?? 0), 0)
  const netDrawer = cashOutKnown ? cashCollected - cashPurchases : null
  const previous = previousDaySales(days)
  const delta = growth(totals.sales, previous)
  const isCalendarToday = date === localDayKey()
  const label = isCalendarToday ? 'مبيعات النهاردة' : `مبيعات ${shortDayLabel(date)}`
  const lastUpdated = timeLabel(new Date().toISOString())

  if (!days.length) {
    // الرقم لسه ما وصلش: بنقول إنه بيتحمّل، مش صفر ومش «مفيش بيانات»
    if (props.loadingSections.days) {
      return (
        <div className="stack home-stack">
          {props.showStatusStrip === false ? null : <BranchStatusStrip items={props.health} />}
          <Card>
            <CardHead title={label} tag="الفرع" />
            <p className="muted loadingline">بنحمّل مبيعات النهاردة…</p>
          </Card>
        </div>
      )
    }
    return (
      <div className="stack home-stack">
        {props.showStatusStrip === false ? null : <BranchStatusStrip items={props.health} />}
        <Card>
          <CardHead title={date ? `مفيش بيانات ليوم ${shortDayLabel(date)}` : 'مفيش يوم بيانات'} tag="الفرع" />
          <Empty text="مفيش صفوف وصلت من الفرع لليوم ده على الموقع. جرّب زر «تحديث» فوق، أو اختار يوم تاني من شريط اليوم." />
        </Card>
      </div>
    )
  }

  return (
    <div className="stack home-stack">
      {/* التلاتة اللي صاحب المحل بيبص عليهم أول ما يفتح: المبيعات، المشتريات، صافي الدرج */}
      <div className="statgrid home-three">
        <div className="card stat">
          <div className="k">{label}</div>
          <div className="v">
            {formatAmount(totals.sales)}
            <small>{currencySymbol(currency)}</small>
          </div>
          <div className="muted">
            المحصّل {totals.collected !== null ? formatMoney(totals.collected, currency) : '—'} · الطلبات {formatAmount(totals.orders)}
            {delta !== null ? ` · ${delta >= 0 ? '▲' : '▼'} ${Math.abs(Math.round(delta))}% عن أمس` : ''}
          </div>
        </div>

        <div className="card stat">
          <div className="k">المشتريات</div>
          <div className="v">
            {purchasesKnown ? formatMoney(purchases.total, currency) : '—'}
          </div>
          <div className="muted">
            {purchasesKnown
              ? `خامات ${formatMoney(purchases.raw, currency)} · غير خامات ${formatMoney(purchases.other, currency)}`
              : 'الفرع لسه ما رفعش مشترياته'}
          </div>
        </div>

        <div className="card stat">
          <div className="k">صافي الدرج</div>
          <div className="v">
            {netDrawer !== null ? formatMoney(netDrawer, currency) : '—'}
          </div>
          <div className="muted">
            {netDrawer !== null
              ? `المحصل نقدي ${formatMoney(cashCollected, currency)} ناقص مشتريات من الدرج ${formatMoney(cashPurchases, currency)}`
              : 'مستني مشتريات اليوم ترفع من الفرع'}
          </div>
        </div>
      </div>

      <div className="herofoot home-foot">
        <span>آخر تحديث {lastUpdated}</span>
        {previous !== null ? <span>أمس {formatMoney(previous, currency)}</span> : null}
      </div>
    </div>
  )
}
