import type { ReactNode } from 'react'
import type {
  Branch,
  BusinessDay,
  CurrencyCode,
  OrderRow,
  PaymentSplit,
  SoldItem,
  StaffShift
} from '../data/types'
import {
  currencyCountry,
  currencySymbol,
  dayLabel,
  formatAmount,
  formatMoney,
  formatQuantity,
  formatSpan,
  orderKindLabel,
  paymentLabel,
  timeLabel,
  weekdayShort
} from '../lib/format'
import { sumSales } from '../lib/aggregate'
import { deviceLabel, deviceState, type BranchHealth, type RefreshCheck } from '../lib/health'
import { durationLabel } from '../lib/format'
import {
  AlertIcon,
  BellIcon,
  BoxIcon,
  MailIcon,
  CalendarIcon,
  ChevronLeftIcon,
  ChevronRightIcon,
  CloseIcon,
  HomeIcon,
  MoreIcon,
  OpsIcon,
  PlusIcon,
  RefreshIcon,
  SalesIcon,
  StoreIcon,
  TrashIcon
} from './icons'

export type Route =
  | 'home'
  | 'sales'
  | 'ops'
  | 'inventory'
  | 'more'
  | 'returns'
  | 'alerts'
  | 'complaints'
  | 'admin'

export const PAYMENT_COLORS: Record<string, string> = {
  cash: '#41C98E',
  card: '#5FA8D3',
  wallet: '#E3B04B'
}

export function Card({ children, className = '' }: { children: ReactNode; className?: string }) {
  return <section className={`card ${className}`.trim()}>{children}</section>
}

export function CardHead({ title, tag }: { title: string; tag?: ReactNode }) {
  return (
    <div className="card-h">
      <h2>{title}</h2>
      {tag ? <span className="tag">{tag}</span> : null}
    </div>
  )
}

export function Empty({ text }: { text: string }) {
  return <p className="empty">{text}</p>
}

export function Hero({
  label,
  amount,
  currency,
  delta,
  foot
}: {
  label: string
  amount: number
  currency: CurrencyCode
  delta: number | null
  foot?: string
}) {
  const up = delta !== null && delta >= 0
  return (
    <div className="hero">
      <div className="lbl">
        <span>{label}</span>
        {delta !== null ? (
          <span className={`chip ${up ? 'up' : 'down'}`}>
            {up ? 'زيادة' : 'أقل'} {Math.abs(Math.round(delta))}% عن أمس
          </span>
        ) : null}
      </div>
      <div className="money">
        <b>{formatAmount(amount)}</b>
        <span>{currencySymbol(currency)}</span>
      </div>
      {foot ? <div className="foot">{foot}</div> : null}
    </div>
  )
}

/** كارت المبيعات برقمين: المحصّل والمسجّل. */
export function SalesHero({
  label,
  billed,
  collected,
  commission,
  currency,
  delta,
  foot
}: {
  label: string
  /** المسجّل: كل الفواتير المسجلة، بما فيها المفتوحة */
  billed: number
  /** المحصّل: اللي اتقبض فعلًا. null = التطبيق لسه بيبعتش الرقم */
  collected: number | null
  /** عمولة الدليفري على نفس الطلبات. null = مش مبعوتة */
  commission?: number | null
  currency: CurrencyCode
  delta: number | null
  foot?: string
}) {
  const up = delta !== null && delta >= 0
  return (
    <div className="hero">
      <div className="lbl">
        <span>{label}</span>
        {delta !== null ? (
          <span className={`chip ${up ? 'up' : 'down'}`}>
            {up ? 'زيادة' : 'أقل'} {Math.abs(Math.round(delta))}% عن أمس
          </span>
        ) : null}
      </div>
      <div className={`duo ${collected === null ? 'single' : ''}`}>
        {collected !== null ? (
          <div className="fig collected">
            <span className="k">المحصّل</span>
            <b>{formatAmount(collected)}</b>
            <span className="cur">{currencySymbol(currency)}</span>
          </div>
        ) : null}
        <div className="fig">
          <span className="k">المسجّل</span>
          <b>{formatAmount(billed)}</b>
          <span className="cur">{currencySymbol(currency)}</span>
        </div>
      </div>
      <p className="hero-note">
        {collected !== null
          ? 'المحصّل = اللي اتقبض فعلًا (كاش وفيزا ومحفظة). المسجّل = كل الفواتير المسجلة، بما فيها اللي لسه مفتوحة.'
          : 'المحصّل لسه مش بيوصل من تطبيق الفرع، فالرقم اللي فوق هو المسجّل: كل الفواتير المسجلة، بما فيها اللي لسه مفتوحة.'}
      </p>
      {commission !== null && commission !== undefined ? (
        <p className="hero-note hero-net">
          بعد عمولة الدليفري ({formatMoney(commission, currency)}):{' '}
          <b>{formatMoney(billed - commission, currency)}</b> — الرقم ده هو اللي تطبيق الفرع بيعرضه.
        </p>
      ) : null}
      {foot ? <div className="foot">{foot}</div> : null}
    </div>
  )
}

export function StatCard({ label, value, unit }: { label: string; value: string; unit?: string }) {
  return (
    <div className="card stat">
      <div className="k">{label}</div>
      <div className="v">
        {value}
        {unit ? <small>{unit}</small> : null}
      </div>
    </div>
  )
}

export function TrendCard({
  series,
  currency,
  title = 'آخر 7 أيام',
  metric = 'billed'
}: {
  series: { date: string; sales: number }[]
  currency: CurrencyCode
  title?: string
  /** أي رقم بيرسمه الخط: المسجّل (افتراضي) أو المحصّل */
  metric?: 'billed' | 'collected'
}) {
  const total = sumSales(series)
  const width = 640
  const height = 190
  const padX = 8
  const padY = 18
  const values = series.map((point) => point.sales)
  const min = Math.min(...values)
  const max = Math.max(...values, min + 1)
  const span = max - min || 1
  const step = series.length > 1 ? (width - padX * 2) / (series.length - 1) : 0
  const points = values.map((value, index) => {
    const x = padX + index * step
    const y = padY + (1 - (value - min) / span) * (height - padY * 2)
    return [x, Math.round(y * 10) / 10] as const
  })
  const line = points.map((point) => `${point[0]} ${point[1]}`).join(' L')
  const last = points[points.length - 1]

  return (
    <Card>
      <CardHead title={title} tag={formatMoney(total, currency)} />
      <p className="muted small">
        {metric === 'collected'
          ? 'الخط بيوضّح المحصّل: اللي اتقبض فعلًا.'
          : 'الخط بيوضّح المسجّل: كل الفواتير المسجلة، بما فيها اللي لسه مفتوحة.'}
      </p>
      {series.length > 1 ? (
        <>
          <div className="chart">
            <svg
              viewBox={`0 0 ${width} ${height}`}
              role="img"
              aria-label={`${metric === 'collected' ? 'المحصّل' : 'المسجّل'} — ${title}`}
            >
              <defs>
                <linearGradient id="chartFill" x1="0" y1="0" x2="0" y2="1">
                  <stop offset="0%" stopColor="#41C98E" stopOpacity="0.3" />
                  <stop offset="100%" stopColor="#41C98E" stopOpacity="0" />
                </linearGradient>
              </defs>
              <path d={`M${line} L${last[0]} ${height} L${points[0][0]} ${height} Z`} fill="url(#chartFill)" />
              <path
                d={`M${line}`}
                fill="none"
                stroke="#41C98E"
                strokeWidth="2.3"
                strokeLinecap="round"
                strokeLinejoin="round"
              />
              <circle cx={last[0]} cy={last[1]} r="7.5" fill="#41C98E" opacity="0.16" />
              <circle cx={last[0]} cy={last[1]} r="3.6" fill="#41C98E" />
            </svg>
          </div>
          <div className="lbls">
            {[...series].reverse().map((point, index) => (
              <span key={point.date} className={index === 0 ? 'on' : ''}>
                {weekdayShort(point.date)}
              </span>
            ))}
          </div>
        </>
      ) : (
        <Empty text="مفيش أيام كفاية لرسم الخط." />
      )}
    </Card>
  )
}

/** أكتر الأصناف مبيعًا بالعدد — من غير أي أسعار أو أرباح. */
export function TopItemsCard({
  items,
  limit,
  title = 'أكتر الأصناف مبيعًا',
  note = 'بالعدد اللي الفرع بيبعته: مرات البيع، أو الدقايق في حالة شرائح الواي فاي. الأصناف اللي اتباعت في أكتر من ساعة بتتجمع مع بعض.',
  tag
}: {
  items: { name: string; quantity: number; category?: string; unit?: string }[]
  limit?: number
  title?: string
  note?: string
  tag?: ReactNode
}) {
  const list = typeof limit === 'number' ? items.slice(0, limit) : items
  // الاسم المتكرر جوه القايمة بيتكتب تحته التصنيف، عشان يبان إنه صنفين مش صنف مكرر
  const nameCount = new Map<string, number>()
  for (const item of list) nameCount.set(item.name, (nameCount.get(item.name) ?? 0) + 1)
  return (
    <Card>
      <CardHead title={title} tag={tag} />
      {list.length ? (
        <>
          <p className="muted small">{note}</p>
          <div className="topitems">
            {list.map((item, index) => (
              <div className="topitem" key={`${item.name}-${index}`}>
                <span className="rank">{index + 1}</span>
                <span className="nm">
                  <span className="nm-t">{item.name}</span>
                  {(nameCount.get(item.name) ?? 0) > 1 && item.category ? (
                    <span className="cat">{item.category}</span>
                  ) : null}
                </span>
                <span className="qty">
                  <b>{formatQuantity(item.quantity, item.unit).value}</b>
                  <small>{formatQuantity(item.quantity, item.unit).unit}</small>
                </span>
              </div>
            ))}
          </div>
        </>
      ) : (
        <Empty text="الفرع ما بعتش أصناف مبيعة لليوم ده. الأصناف بتظهر لما تطبيق الفرع يبعتها مع رفع الساعة." />
      )}
    </Card>
  )
}

export function RankedCard({
  items,
  currency,
  limit = 5,
  tag
}: {
  items: SoldItem[]
  currency: CurrencyCode
  limit?: number
  tag?: string
}) {
  const visible = items.slice(0, limit)
  const maxQuantity = visible.length ? visible[0].quantity : 1
  return (
    <Card>
      <CardHead title="الأكثر بيعًا" tag={tag ?? `${visible.length} أصناف`} />
      {visible.length ? (
        visible.map((item, index) => (
          <div className="row" key={item.name}>
            <div className="rk">{index + 1}</div>
            <div className="it">
              <div className="top">
                <span className="n">{item.name}</span>
                <span className="qty">
                  <b>{formatAmount(item.quantity)}</b>
                  <span>قطعة</span>
                </span>
              </div>
              <div className="m">
                {item.category || 'صنف'} · {formatMoney(item.revenue, currency)}
              </div>
              <div className="bar">
                <i style={{ width: `${Math.max(4, Math.round((item.quantity / maxQuantity) * 100))}%` }} />
              </div>
            </div>
          </div>
        ))
      ) : (
        <Empty text="مفيش أصناف مباعة في اليوم ده." />
      )}
    </Card>
  )
}

export function PaymentCard({
  payments,
  currency,
  salesTotal = 0
}: {
  payments: PaymentSplit[]
  currency: CurrencyCode
  /** مبيعات اليوم: لو فيه مبيعات ومفيش أي مبلغ في طرق الدفع، يعني الفرع ما بعتش التقسيمة */
  salesTotal?: number
}) {
  const total = payments.reduce((sum, payment) => sum + payment.amount, 0)
  if (!total && salesTotal > 0) {
    return (
      <Card>
        <CardHead title="طرق الدفع" tag="مفيش بيانات" />
        <Empty text="الفرع ما بعتش تقسيمة طرق الدفع لليوم ده. المبيعات موجودة، لكن كام كاش وكام كارت مش موضح." />
      </Card>
    )
  }
  let accumulated = 0
  const stops = payments
    .filter((payment) => payment.amount > 0)
    .map((payment) => {
      const from = total ? (accumulated / total) * 100 : 0
      accumulated += payment.amount
      const to = total ? (accumulated / total) * 100 : 0
      return `${PAYMENT_COLORS[payment.method]} ${from.toFixed(2)}% ${to.toFixed(2)}%`
    })
    .join(', ')

  return (
    <Card>
      <CardHead title="طرق الدفع" tag={`${payments.filter((payment) => payment.amount > 0).length} طرق`} />
      <p className="muted small">مجموع المدفوعات ده هو المحصّل نفسه.</p>
      <div className="split">
        <div
          className="donut"
          style={{ background: stops ? `conic-gradient(${stops})` : 'var(--line-2)' }}
          role="img"
          aria-label="توزيع طرق الدفع"
        >
          <div className="in">
            <b>{formatAmount(total)}</b>
            <span>{currencySymbol(currency)}</span>
          </div>
        </div>
        <div className="legend">
          {payments.map((payment) => (
            <div className="leg" key={payment.method}>
              <span className="l">
                <i className="dot" style={{ background: PAYMENT_COLORS[payment.method] }} />
                {paymentLabel(payment.method)}
              </span>
              <span className="r">
                <b>{formatAmount(payment.amount)}</b>
                <span className="pc">{total ? Math.round((payment.amount / total) * 100) : 0}%</span>
              </span>
            </div>
          ))}
        </div>
      </div>
    </Card>
  )
}

export function OrdersCard({
  orders,
  currency,
  title = 'أحدث الطلبات'
}: {
  orders: OrderRow[]
  currency: CurrencyCode
  title?: string
}) {
  return (
    <Card>
      <CardHead title={title} tag={`${orders.length} طلب`} />
      {orders.length ? (
        orders.map((order) => (
          <div className="orow" key={order.id}>
            <div className="it">
              <div className="top">
                <span className="no">{order.number}</span>
                <span className="kind">{orderKindLabel(order.kind)}</span>
                {order.table ? <span className="tbl">طاولة {order.table}</span> : null}
              </div>
              <div className="m">{timeLabel(order.at)}</div>
            </div>
            <div className="amt">
              {formatAmount(order.total)}
              <span>{currencySymbol(currency)}</span>
            </div>
            <span className={`state ${order.status === 'paid' ? 'paid' : order.status === 'open' ? 'open' : 'cancelled'}`}>
              {order.status === 'paid' ? 'مدفوع' : order.status === 'open' ? 'مفتوح' : 'ملغي'}
            </span>
          </div>
        ))
      ) : (
        <Empty text="مفيش طلبات في اليوم ده." />
      )}
    </Card>
  )
}

/** سطر الأوقات تحت الاسم: الدخول، الخروج، والساعات بينهم. */
function shiftTimes(shift: StaffShift): string {
  if (!shift.checkInAt) {
    return shift.status === 'absent' ? 'غايب النهاردة' : 'الفرع ما بعتش تسجيله'
  }
  const parts = [`دخل ${timeLabel(shift.checkInAt)}`]
  if (shift.checkOutAt) {
    parts.push(`خرج ${timeLabel(shift.checkOutAt)}`)
    const span = formatSpan(shift.checkInAt, shift.checkOutAt)
    if (span) parts.push(span)
  } else {
    parts.push('لسه موجود')
  }
  return parts.join(' · ')
}

export function StaffCard({
  shifts,
  branchName,
  dateLabel
}: {
  shifts: StaffShift[]
  branchName?: string
  /** التاريخ الميلادي الحقيقي اللي الحضور بيتسجل تحته */
  dateLabel?: string
}) {
  const present = shifts.filter((shift) => shift.checkedIn).length
  // مفيش أسماء خالص = الفرع ما بعتش حضور، مش «صفر حاضر». الرقم بيبان بس لما يوصل اسم حد.
  const sent = shifts.length > 0
  return (
    <Card>
      <CardHead
        title={[dateLabel ? `حضور ${dateLabel}` : 'حضور اليوم', branchName].filter(Boolean).join(' · ')}
        tag={sent ? `${present} من ${shifts.length}` : 'مفيش بيانات'}
      />
      {shifts.length ? (
        shifts.map((shift) => (
          <div className="srow" key={shift.id}>
            <div className="av" aria-hidden="true">
              {shift.name.charAt(0)}
            </div>
            <div className="nm">
              <b>{shift.name}</b>
              <span>{shift.role || 'موظف'}</span>
              <span className="times">{shiftTimes(shift)}</span>
            </div>
            {shift.lateMinutes > 0 ? <span className="pill late">متأخر {shift.lateMinutes} د</span> : null}
            {/* الحالة بس هنا؛ الأوقات كلها في سطر الأوقات تحت الاسم، عشان ما تتكررش */}
            <span className={`pill ${shift.checkedIn ? (shift.checkOutAt ? 'out' : 'in') : 'out'}`}>
              {shift.checkedIn && shift.checkInAt
                ? shift.checkOutAt
                  ? 'خرج'
                  : 'حاضر'
                : shift.status === 'absent'
                  ? 'غايب'
                  : 'لم يسجل'}
            </span>
          </div>
        ))
      ) : (
        <Empty
          text={`الفرع ما بعتش حضور ${dateLabel ?? 'النهاردة'}. الحضور بيتسجل بتاريخ اليوم الحقيقي، وبيتعرض لما تطبيق الفرع يبعت أسماء الموظفين وتسجيلهم.`}
        />
      )}
    </Card>
  )
}

export function KeyValue({ label, value, tone }: { label: string; value: string; tone?: 'neg' | 'pos' }) {
  return (
    <div className="kv">
      <span>{label}</span>
      <b className={tone ?? ''}>{value}</b>
    </div>
  )
}

export function SumStrip({
  label,
  value,
  barPercent,
  foot,
  tone = 'normal'
}: {
  label: string
  value: string
  barPercent: number
  foot?: string
  tone?: 'normal' | 'low'
}) {
  return (
    <div className="card sum-strip">
      <div className="sum-top">
        <span className="k">{label}</span>
        <span className="v">
          <b>{value}</b>
        </span>
      </div>
      <div className="bar">
        <i className={tone === 'low' ? 'low' : ''} style={{ width: `${Math.min(100, Math.max(2, barPercent))}%` }} />
      </div>
      {foot ? <div className="sum-foot">{foot}</div> : null}
    </div>
  )
}

/**
 * إجمالي الخصومات: مجموع خصومات كل الطلبات المسجلة في اليوم المختار.
 * الرقم بيتجمع من الرفع الساعي. لو الفرع ما بعتش الحقل خالص، الكارت بيقول كده
 * بدل ما يعرض صفر كأنه خصم محسوب.
 */
export function DiscountsCard({
  discounts,
  currency
}: {
  discounts: number | null
  currency: CurrencyCode
}) {
  if (discounts === null) {
    return (
      <Card>
        <CardHead title="إجمالي الخصومات" tag="مفيش بيانات" />
        <Empty text="الفرع ما بعتش إجمالي الخصومات. الخصم بيتعرض لما تطبيق الفرع يبعته مع رفع الساعة." />
      </Card>
    )
  }
  return (
    <Card>
      <CardHead title="إجمالي الخصومات" tag={formatMoney(discounts, currency)} />
      <p className="muted small">مجموع خصومات كل الطلبات المسجلة في اليوم المختار.</p>
    </Card>
  )
}

export function CurrencySwitch({
  options,
  value,
  onChange
}: {
  options: { currency: CurrencyCode; amount: number; branches: number }[]
  value: CurrencyCode
  onChange: (currency: CurrencyCode) => void
}) {
  if (options.length < 2) return null
  return (
    <div className="currency-switch" role="group" aria-label="العملة">
      {options.map((option) => (
        <button
          key={option.currency}
          type="button"
          className={option.currency === value ? 'on' : ''}
          onClick={() => onChange(option.currency)}
          aria-pressed={option.currency === value}
        >
          <b>{formatMoney(option.amount, option.currency)}</b>
          <small>
            {currencyCountry(option.currency)} · {option.branches} فرع
          </small>
        </button>
      ))}
    </div>
  )
}

export function BranchBar({
  branches,
  value,
  onChange,
  onAddBranch,
  onRemoveBranch
}: {
  branches: Branch[]
  value: string
  onChange: (branchId: string) => void
  /** بيظهر لحساب المالك بس: يضيف فرع بكود المطعم */
  onAddBranch?: () => void
  /** بيظهر لحساب المالك بس: يشيل الفرع اللي واقف عليه من حسابه */
  onRemoveBranch?: () => void
}) {
  // الفروع بتتزحلق لوحدها، و«إضافة فرع» و«إزالة فرع» قاعدين ثابتين على الشمال:
  // مع كذا فرع كانوا بيتزحلقوا بره الشاشة على الموبايل، والمالك يفضل يدوّر عليهم.
  return (
    <div className="branchbar" role="group" aria-label="الفروع">
      <div className="branchbar-scroll">
        <button
          type="button"
          className={`chipbtn ${value === 'all' ? 'on' : ''}`}
          onClick={() => onChange('all')}
          aria-pressed={value === 'all'}
        >
          <StoreIcon size={15} />
          كل الفروع
        </button>
        {branches.map((branch) => (
          <button
            key={branch.id}
            type="button"
            className={`chipbtn ${value === branch.id ? 'on' : ''}`}
            onClick={() => onChange(branch.id)}
            aria-pressed={value === branch.id}
          >
            {branch.name}
            <span className="cur">{currencySymbol(branch.currency)}</span>
          </button>
        ))}
      </div>
      {onAddBranch || onRemoveBranch ? (
        <div className="branchbar-actions">
          {onAddBranch ? (
            <button type="button" className="chipbtn add" onClick={onAddBranch}>
              <PlusIcon size={15} />
              إضافة فرع
            </button>
          ) : null}
          {onRemoveBranch && branches.length ? (
            <button
              type="button"
              className="chipbtn remove icon"
              onClick={onRemoveBranch}
              aria-label="إزالة الفرع من حسابي"
              title="إزالة الفرع من حسابي"
            >
              <TrashIcon size={16} />
            </button>
          ) : null}
        </div>
      ) : null}
    </div>
  )
}

export function DayNav({
  date,
  latestDate,
  isToday,
  latestIsCalendarToday,
  onOlder,
  onNewer,
  onToday,
  onOpen
}: {
  date: string
  latestDate: string
  isToday: boolean
  latestIsCalendarToday: boolean
  onOlder: () => void
  onNewer: () => void
  onToday: () => void
  onOpen: () => void
}) {
  return (
    <div className="daynav">
      <button type="button" className="dayarrow" onClick={onOlder} aria-label="اليوم السابق">
        <ChevronRightIcon />
      </button>
      <button type="button" className="daypick" onClick={onOpen} aria-expanded={false}>
        <CalendarIcon size={15} />
        {/* مفيش تاريخ من عندنا: لو مفيش يوم بيانات، بنقول كده بدل ما نعرض تاريخ التقويم
            كأنه يوم الفرع. */}
        <span>{date ? dayLabel(date) : 'مفيش يوم بيانات'}</span>
        <span className="caret">▾</span>
      </button>
      <button
        type="button"
        className="dayarrow"
        onClick={onNewer}
        aria-label="اليوم التالي"
        disabled={date >= latestDate}
      >
        <ChevronLeftIcon />
      </button>
      {!isToday ? (
        <button type="button" className="todaybtn" onClick={onToday}>
          {latestIsCalendarToday ? 'اليوم' : 'آخر يوم'}
        </button>
      ) : null}
    </div>
  )
}

export function DaySheet({
  days,
  value,
  onSelect,
  onClose
}: {
  days: BusinessDay[]
  value: string
  onSelect: (date: string) => void
  onClose: () => void
}) {
  return (
    <div className="sheet-backdrop" role="dialog" aria-modal="true" aria-label="اختيار اليوم" onClick={onClose}>
      <div className="sheet" onClick={(event) => event.stopPropagation()}>
        <div className="sheet-head">
          <h3>اختار اليوم</h3>
          <button type="button" className="iconbtn" onClick={onClose} aria-label="إغلاق">
            <CloseIcon />
          </button>
        </div>
        <div className="sheet-body">
          {days.map((day) => (
            <button
              key={day.id}
              type="button"
              className={`dayrow ${day.date === value ? 'on' : ''}`}
              onClick={() => {
                onSelect(day.date)
                onClose()
              }}
            >
              <span className="d1">{dayLabel(day.date)}</span>
              <span className="d2">
                يوم {day.number}
                {day.status === 'open' ? ' · مفتوح' : ''}
              </span>
            </button>
          ))}
        </div>
      </div>
    </div>
  )
}

export function Header({
  title,
  sub,
  alertCount,
  onAlerts,
  complaintCount = 0,
  onComplaints,
  onRefresh,
  refreshing = false
}: {
  title: string
  sub: string
  alertCount: number
  onAlerts: () => void
  /** عدد الشكاوى اللي لسه ما اتقريتش. الشكاوى زي الرسايل، فليها عدّاد لوحدها. */
  complaintCount?: number
  onComplaints?: () => void
  onRefresh: () => void
  refreshing?: boolean
}) {
  return (
    <div className="head">
      <div>
        <h1>{title}</h1>
        <div className="sub">{sub}</div>
      </div>
      <div className="head-actions">
        <button type="button" className={`iconbtn ${refreshing ? 'busy' : ''}`} onClick={onRefresh} aria-label="تحديث" disabled={refreshing}>
          <RefreshIcon size={17} />
        </button>
        {onComplaints ? (
          <button
            type="button"
            className={`bell ${complaintCount > 0 ? 'has-unread' : ''}`}
            onClick={onComplaints}
            aria-label={`شكاوى العملاء، ${complaintCount} غير مقروءة`}
          >
            <MailIcon />
            {complaintCount > 0 ? <span className="badge">{complaintCount}</span> : null}
          </button>
        ) : null}
        <button type="button" className="bell" onClick={onAlerts} aria-label={`التنبيهات، ${alertCount}`}>
          <BellIcon />
          {alertCount > 0 ? <span className="badge">{alertCount}</span> : null}
        </button>
        <div className="avatar" aria-hidden="true">
          ن
        </div>
      </div>
    </div>
  )
}

const TABS: { route: Route; label: string; icon: (props: { size?: number }) => ReactNode }[] = [
  { route: 'home', label: 'الرئيسية', icon: HomeIcon },
  { route: 'sales', label: 'المبيعات', icon: SalesIcon },
  { route: 'ops', label: 'التشغيل', icon: OpsIcon },
  { route: 'inventory', label: 'المخزن', icon: BoxIcon },
  { route: 'more', label: 'المزيد', icon: MoreIcon }
]

export function TabBar({ route, onNavigate }: { route: Route; onNavigate: (route: Route) => void }) {
  const active: Route =
    route === 'returns' || route === 'alerts' || route === 'complaints' ? 'more' : route
  return (
    <nav className="nav" aria-label="أقسام التطبيق">
      {TABS.map((tab) => (
        <button
          key={tab.route}
          type="button"
          className={`it ${active === tab.route ? 'on' : ''}`}
          onClick={() => onNavigate(tab.route)}
          aria-current={active === tab.route ? 'page' : undefined}
        >
          <tab.icon size={20} />
          <span>{tab.label}</span>
        </button>
      ))}
    </nav>
  )
}

export function AlertRow({
  tone,
  title,
  detail,
  meta
}: {
  tone: 'stock' | 'cash' | 'order' | 'staff'
  title: string
  detail: string
  meta: string
}) {
  const icon = tone === 'stock' ? <BoxIcon size={16} /> : tone === 'staff' ? <OpsIcon size={16} /> : <AlertIcon size={16} />
  return (
    <div className="alert">
      <div className={`ic ${tone}`} aria-hidden="true">
        {icon}
      </div>
      <div className="body">
        <div className="t">{title}</div>
        <div className="d">{detail}</div>
        <div className="meta">{meta}</div>
      </div>
    </div>
  )
}

export function MoreRow({
  icon,
  label,
  value,
  onClick
}: {
  icon: ReactNode
  label: string
  value: string
  onClick: () => void
}) {
  return (
    <button type="button" className="more-row" onClick={onClick}>
      <div className="ic more" aria-hidden="true">
        {icon}
      </div>
      <div className="mr-body">
        <b>{label}</b>
        <span>{value}</span>
      </div>
      <ChevronRightIcon size={16} />
    </button>
  )
}


/* ------------------------------ حالة رفع الفروع ------------------------------ */

export function healthText(item: BranchHealth): string {
  if (item.state === 'never') return 'الجهاز مش متصل · لسه ما رفعش ولا مرة'
  const time = item.lastSeenAt ? timeLabel(item.lastSeenAt) : ''
  const since = durationLabel(item.minutes ?? 0)
  if (item.state === 'stale') return `الجهاز مش متصل · آخر رفع ${time} · بقاله ${since}`
  return `الجهاز متصل · آخر رفع ${time} · بقاله ${since}`
}

export function SyncBanner({ items }: { items: BranchHealth[] }) {
  const problems = items.filter((item) => item.state !== 'live')
  if (!problems.length) return null
  return (
    <div className="notice warn syncbanner" role="status">
      {problems.map((item) => (
        <div key={item.branchId}>
          <b>{item.name}: </b>
          {item.state === 'never'
            ? 'الجهاز مش متصل. لسه ما وصلش أي رفع من الفرع ده.'
            : `الجهاز مش متصل · آخر رفع ${item.lastSeenAt ? timeLabel(item.lastSeenAt) : '—'} (بقاله ${durationLabel(
                item.minutes ?? 0
              )}). اللي على الموقع آخر حاجة وصلت بس.`}
        </div>
      ))}
    </div>
  )
}

/**
 * سطر حالة الجهاز لكل فرع مختار: متصل ولا لأ، وآخر رفع امتى.
 * ده اللي بيخلي الحقيقة ظاهرة على طول، مش بعد ما يضغط «تحديث» بس.
 */
export function SyncTruth({
  items,
  checks
}: {
  items: BranchHealth[]
  checks: Record<string, RefreshCheck>
}) {
  if (!items.length) return null
  return (
    <div className="synctruth" role="status">
      {items.map((item) => {
        const state = deviceState(item, checks[item.branchId])
        return (
          <div className="hrow" key={item.branchId}>
            <span
              className={`hdot ${state === 'online' ? 'live' : state === 'never' ? 'never' : 'stale'}`}
              aria-hidden="true"
            />
            <div className="hit">
              <b>{item.name}</b>
              <span>
                {state === 'never'
                  ? 'الجهاز مش متصل · لسه ما رفعش ولا مرة'
                  : `${deviceLabel(state)} · آخر رفع ${item.lastSeenAt ? timeLabel(item.lastSeenAt) : '—'} · بقاله ${durationLabel(
                      item.minutes ?? 0
                    )}`}
              </span>
            </div>
          </div>
        )
      })}
    </div>
  )
}

export function BranchStatusStrip({ items }: { items: BranchHealth[] }) {
  if (!items.length) return null
  const live = items.filter((item) => item.state === 'live').length
  return (
    <Card className="branchstatus">
      <CardHead title="حالة رفع البيانات" tag={`${live} من ${items.length} متصل`} />
      {items.map((item) => (
        <div className="hrow" key={item.branchId}>
          <span className={`hdot ${item.state}`} aria-hidden="true" />
          <div className="hit">
            <b>{item.name}</b>
            <span>{healthText(item)}</span>
          </div>
        </div>
      ))}
    </Card>
  )
}
