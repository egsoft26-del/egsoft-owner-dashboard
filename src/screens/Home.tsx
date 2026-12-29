import { dayTotals, growth, previousDaySales } from '../lib/aggregate'
import { currencySymbol, formatAmount, formatMoney, localDayKey, shortDayLabel, timeLabel } from '../lib/format'
import { BranchStatusStrip, Card, CardHead, Empty } from '../components/ui'
import type { ScreenProps } from './shared'

/**
 * مبيعات اليوم: رقم واحد كبير هو المسجّل، وجنبه المحصّل، وتحته الفرق عن أمس.
 * مفيش حاجة تانية هنا: التفاصيل في «الطلبات» و«المبيعات التفصيلية».
 */
export function HomeScreen(props: ScreenProps) {
  const { days, currency, date } = props
  const totals = dayTotals(days)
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
    <div className="hero-wrap">
      <div className="herobig reveal">
        <div className="herotop">
          <span className="herok">{label}</span>
          {delta !== null ? (
            <span className={`deltachip ${delta >= 0 ? 'up' : 'down'}`}>
              {delta >= 0 ? '▲' : '▼'} {Math.abs(Math.round(delta))}% عن أمس
            </span>
          ) : null}
        </div>

        <div className="bigmoney">
          <b className="num">{formatAmount(totals.sales)}</b>
          <span className="bigcur">{currencySymbol(currency)}</span>
        </div>

        <div className="heroline">
          <span className="herocollected">
            <i>المحصّل</i>
            <b>{totals.collected !== null ? formatMoney(totals.collected, currency) : '—'}</b>
          </span>
          <span className="heroorders">
            <i>الطلبات</i>
            <b>{formatAmount(totals.orders)}</b>
          </span>
        </div>

        <div className="herofoot">
          <span>آخر تحديث {lastUpdated}</span>
          {previous !== null ? <span>أمس {formatMoney(previous, currency)}</span> : null}
        </div>
      </div>
    </div>
  )
}
