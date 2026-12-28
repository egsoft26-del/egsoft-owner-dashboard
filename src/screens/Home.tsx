import { dayTotals, growth, mergeItems, previousDaySales, salesSeries } from '../lib/aggregate'
import { currencySymbol, formatAmount, formatMoney, localDayKey, shortDayLabel, timeLabel } from '../lib/format'
import { BranchStatusStrip, Card, CardHead, CurrencySwitch, Empty, SalesHero, StatCard, TopItemsCard, TrendCard } from '../components/ui'
import type { ScreenProps } from './shared'

export function HomeScreen(props: ScreenProps) {
  const { days, currency, isToday, date } = props
  const totals = dayTotals(days)
  const previous = previousDaySales(days)
  const delta = growth(totals.sales, previous)
  const series = salesSeries(props.trend, currency)
  const items = mergeItems(days)
  const lastUpdated = timeLabel(new Date().toISOString())
  // «اليوم» معناها تاريخ التقويم بس. يوم التشغيل بتاع الفرع بيتسلسل وممكن يكون يوم تاني،
  // فبنسمّي اليوم بتاريخه عشان الرقم ما يبانش كأنه مبيعات النهاردة وهو مش كده.
  const isCalendarToday = date === localDayKey()
  const salesLabel = isCalendarToday ? 'مبيعات اليوم' : `مبيعات ${shortDayLabel(date)}`

  // مفيش صفوف خالص لليوم ده: بنقولها صريحة بدل ما نعرض أصفار وتحتهم ملاحظة
  // بتتكلم عن المحصّل كأن المشكلة في رقم مش في يوم فاضي.
  if (!days.length) {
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
      {props.showStatusStrip === false ? null : <BranchStatusStrip items={props.health} />}

      {props.showCurrencySwitch === false ? null : (
        <CurrencySwitch options={props.currencyOptions} value={currency} onChange={props.onCurrency} />
      )}

      <SalesHero
        label={salesLabel}
        billed={totals.sales}
        collected={totals.collected}
        commission={totals.deliveryCommission}
        currency={currency}
        delta={delta}
        foot={
          previous !== null
            ? `آخر تحديث ${lastUpdated} · اليوم السابق ${formatMoney(previous, currency)}`
            : `آخر تحديث ${lastUpdated}`
        }
      />

      <div className="pair">
        <StatCard label="عدد الطلبات" value={formatAmount(totals.orders)} unit="طلب" />
        <StatCard label="متوسط الطلب" value={formatAmount(totals.averageOrder, true)} unit={currencySymbol(currency)} />
      </div>

      <TrendCard series={series} currency={currency} title={isToday ? 'آخر 7 أيام' : 'الأيام السبعة حتى اليوم المختار'} />

      <div className="pair">
        {isToday ? (
          <>
            <StatCard label="طاولات مفتوحة" value={formatAmount(totals.openTables)} unit="طاولة" />
            <StatCard label="دليفري جاري" value={formatAmount(totals.runningDelivery)} unit="طلب" />
          </>
        ) : (
          <>
            <StatCard label="طلبات ملغية" value={formatAmount(totals.cancelledOrders)} unit="طلب" />
            <StatCard label="مصروفات اليوم" value={formatAmount(totals.expenseTotal)} unit={currencySymbol(currency)} />
          </>
        )}
      </div>

    </div>
  )
}
