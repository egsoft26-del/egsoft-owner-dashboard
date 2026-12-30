// قراءة فقط من مشروع Supabase بتاع لوحة المالك.
// نفس واجهة DashboardSource، فالشاشات ما بتعرفش إن المصدر اتغيّر.
//
// الجداول: shops / branches / hourly_summaries / staff / attendance
// (المخطط كامل في egsoft-dashboard-schema.sql، و RLS بتخلي المالك يشوف متجره بس)

import { supabase } from '../../lib/supabase'
import type {
  Branch,
  BranchDay,
  BranchOps,
  BusinessDay,
  CurrencyCode,
  DashboardSource,
  DayData,
  ExpenseLine,
  InventoryRow,
  OrderRow,
  PaymentSplit,
  PurchasesSummary,
  ReturnRecord,
  SoldItem,
  TrendPoint
} from '../types'
import { localDayKey } from '../../lib/format'
import { byQuantity } from '../../lib/aggregate'

type Row = Record<string, unknown>

const num = (value: unknown): number => {
  const parsed = Number(value)
  return Number.isFinite(parsed) ? parsed : 0
}

const text = (value: unknown): string => (typeof value === 'string' ? value : '')

// أسماء الحقول زي ما التطبيق بيبعتها:
//   billed_total             = المسجّل (نفس sales_total، مش بيتجمعوا مع بعض)
//   collected_total          = المحصّل
//   delivery_commissions_total = عمولة الدليفري على نفس الطلبات (اختياري)
const COLLECTED_PAYLOAD_FIELD: string | null = 'collected_total'
const COMMISSION_PAYLOAD_FIELD: string | null = 'delivery_commissions_total'

const numOrNull = (value: unknown): number | null => {
  if (value === null || value === undefined || value === '') return null
  const parsed = Number(value)
  return Number.isFinite(parsed) ? parsed : null
}

/** مجموع حقل من payload صفوف اليوم. null لو الحقل مش معروف أو ناقص في أي صف. */
function payloadTotal(rows: Row[], field: string | null): number | null {
  if (!field) return null
  let total = 0
  for (const row of rows) {
    const payload = (row.payload ?? {}) as Record<string, unknown>
    const value = numOrNull(payload[field])
    if (value === null) return null
    total += value
  }
  return total
}

function client() {
  if (!supabase) throw new Error('إعدادات Supabase غير مكتملة.')
  return supabase
}

function clock(value: unknown, fallback: string): string {
  const raw = text(value)
  return raw.length >= 5 ? raw.slice(0, 5) : fallback
}

/** الفرع بيتعامل كأنه شغال لو تطبيقه رفع بيانات في آخر 90 دقيقة. */
function isLive(lastSeen: unknown): boolean {
  const stamp = new Date(text(lastSeen)).getTime()
  return Number.isFinite(stamp) && Date.now() - stamp < 90 * 60 * 1000
}

export function shiftDay(dayKey: string, delta: number): string {
  const date = new Date(`${dayKey}T12:00:00`)
  date.setDate(date.getDate() + delta)
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`
}

async function branchRows(): Promise<Row[]> {
  const { data, error } = await client().from('branches').select('*').order('created_at')
  if (error) throw new Error(error.message)
  return (data ?? []) as Row[]
}

export function toBranch(row: Row): Branch {
  const currency = text(row.currency).toUpperCase()
  return {
    id: text(row.id),
    name: text(row.name),
    city: text(row.code),
    // الفرع ممكن يكون شغال بأي كود عملة كتبه وقت التثبيت، فبناخده زي ما هو.
    currency: (currency || 'EGP') as CurrencyCode,
    isOpen: isLive(row.last_seen_at),
    handedOverAt: (row.handed_over_at as string | null) ?? null,
    opensAt: clock(row.opens_at, '10:00'),
    closesAt: clock(row.closes_at, '02:00'),
    lastSeenAt: text(row.last_seen_at) || null
  }
}

/** الساعة في توقيت القاهرة، بالشكل اللي يترسم على الشاشة: 2 م / 11 ص. */
function hourLabel(value: unknown): string {
  const stamp = new Date(text(value))
  if (!Number.isFinite(stamp.getTime())) return ''
  const parts = new Intl.DateTimeFormat('ar-EG-u-nu-latn', {
    timeZone: 'Africa/Cairo',
    hour: 'numeric',
    hour12: true
  }).formatToParts(stamp)
  const hour = parts.find((part) => part.type === 'hour')?.value ?? ''
  const period = parts.find((part) => part.type === 'dayPeriod')?.value ?? ''
  return `${hour} ${period}`.trim()
}

function asArray(value: unknown): Row[] {
  return Array.isArray(value) ? (value as Row[]) : []
}

export interface SummaryRow extends Row {
  branch_id?: unknown
  business_date?: unknown
  bucket_hour?: unknown
  sales_total?: unknown
  orders_count?: unknown
  cash_total?: unknown
  card_total?: unknown
  wallet_total?: unknown
  cancelled_orders?: unknown
  cancelled_amount?: unknown
  open_tables?: unknown
  running_delivery?: unknown
  top_items?: unknown
  expenses?: unknown
  expenses_total?: unknown
  discounts_total?: unknown
  returns_count?: unknown
  returns_amount?: unknown
  returns_items?: unknown
}

// التطبيق ممكن يبعت اسم الصنف أو عدده بمفاتيح مختلفة، فبنسيب احتمالين لكل حقل
// بدل ما نرجّع صفر من غير ما نلاحظ.
function firstNumber(item: Row, keys: string[]): number {
  for (const key of keys) {
    const value = numOrNull(item[key])
    if (value !== null) return value
  }
  return 0
}

function firstText(item: Row, keys: string[]): string {
  for (const key of keys) {
    const value = text(item[key])
    if (value) return value
  }
  return ''
}

function mergeItems(rows: SummaryRow[]): SoldItem[] {
  const map = new Map<string, SoldItem>()
  let anonymous = 0
  for (const row of rows) {
    for (const item of asArray(row.top_items)) {
      const id = firstText(item, ['product_id', 'id'])
      const name = firstText(item, ['name', 'item', 'title', 'item_name']) || 'صنف'
      // التجميع بمعرّف المنتج. الاسم للعرض بس.
      const key = id ? `id:${id}` : `anonymous:${anonymous++}`
      const unit = firstText(item, ['unit'])
      const current = map.get(key) ?? {
        id,
        name: name.trim(),
        category: firstText(item, ['category', 'group']),
        quantity: 0,
        revenue: 0,
        unit
      }
      if (!current.unit && unit) current.unit = unit
      current.quantity += firstNumber(item, ['quantity', 'qty', 'count', 'units', 'sold'])
      current.revenue += firstNumber(item, ['revenue', 'amount', 'total', 'sales'])
      map.set(key, current)
    }
  }
  return [...map.values()].sort(byQuantity)
}

function mergeExpenses(rows: SummaryRow[]): ExpenseLine[] {
  const map = new Map<string, ExpenseLine>()
  for (const row of rows) {
    for (const line of asArray(row.expenses)) {
      const category = text(line.category) || 'مصروف'
      const current = map.get(category) ?? { category, amount: 0 }
      current.amount += num(line.amount)
      map.set(category, current)
    }
  }
  return [...map.values()].sort((a, b) => b.amount - a.amount)
}

function collectReturns(rows: SummaryRow[]): ReturnRecord[] {
  const records: ReturnRecord[] = []
  for (const row of rows) {
    asArray(row.returns_items).forEach((item, index) => {
      records.push({
        id: `${text(row.bucket_hour)}-${index}`,
        kind: text(item.kind) === 'refund' ? 'refund' : 'cancel',
        reference: text(item.reference) || '—',
        amount: num(item.amount),
        reason: text(item.reason),
        by: text(item.by),
        at: text(item.at) || text(row.bucket_hour),
        branchId: text(row.branch_id),
        date: text(row.business_date).slice(0, 10)
      })
    })
  }
  return records.sort((a, b) => (a.at < b.at ? 1 : -1))
}

async function summariesFor(branchIds: string[], date: string): Promise<SummaryRow[]> {
  if (!branchIds.length) return []
  const { data, error } = await client()
    .from('hourly_summaries')
    .select('*')
    .in('branch_id', branchIds)
    .eq('business_date', date)
    .order('bucket_hour')
  if (error) throw new Error(error.message)
  return (data ?? []) as SummaryRow[]
}

/**
 * مشتريات اليوم من view purchases_daily (بيتكتب من تطبيق الفرع بـpush_purchases).
 * مفيش صف = null، وده معناه «مش متاح» مش «صفر»: ممكن اليوم اتشال بقاعدة المساحة،
 * أو الفرع ما رفعش مشترياته لسه.
 */
async function purchasesFor(branchIds: string[], date: string): Promise<Map<string, PurchasesSummary>> {
  const map = new Map<string, PurchasesSummary>()
  if (!branchIds.length) return map
  const { data, error } = await client()
    .from('purchases_daily')
    .select('branch_id,business_date,raw_total,other_total,total,lines,cash_total,updated_at')
    .in('branch_id', branchIds)
    .eq('business_date', date)
  // الجدول لسه ما اتعملش على المشروع: مش خطأ بيمنع الشاشة، بس بنقول «مش متاح».
  if (error) return map
  for (const row of (data ?? []) as Row[]) {
    const branchId = text(row.branch_id)
    if (!branchId) continue
    map.set(branchId, {
      raw: num(row.raw_total),
      other: num(row.other_total),
      total: num(row.total),
      lines: num(row.lines),
      cashTotal: row.cash_total === null || row.cash_total === undefined ? null : num(row.cash_total),
      updatedAt: row.updated_at ? text(row.updated_at) : null
    })
  }
  return map
}

/**
 * مجموع حقل مش كل صف بيبعته: لو ولا صف بعت الرقم، النتيجة null
 * (يعني «الفرع ما بعتش»)، مش صفر.
 */
function sumSent(rows: SummaryRow[], key: string): number | null {
  let total: number | null = null
  for (const row of rows) {
    const value = numOrNull(row[key])
    if (value === null) continue
    total = (total ?? 0) + value
  }
  return total
}

/**
 * المحصّل: الرقم اللي الفرع بعته. لو ما بعتوش، مجموع طرق الدفع اللي بعتها هو
 * نفس المحصّل (الكاش + الكارت + المحفظة). لو مفيش تقسيمة أصلًا، null — مش صفر.
 */
function collectedOf(rows: Row[], payments: PaymentSplit[]): number | null {
  const sent = payloadTotal(rows, COLLECTED_PAYLOAD_FIELD)
  if (sent !== null) return sent
  const paid = payments.reduce((sum, payment) => sum + payment.amount, 0)
  return paid > 0 ? paid : null
}

export function buildBranchDay(branch: Branch, date: string, rows: SummaryRow[], previousSales: number | null, purchases: PurchasesSummary | null = null): BranchDay {
  const sales = rows.reduce((sum, row) => sum + num(row.sales_total), 0)
  const orders = rows.reduce((sum, row) => sum + num(row.orders_count), 0)
  const latest = rows.length ? rows[rows.length - 1] : undefined
  const payments: PaymentSplit[] = [
    { method: 'cash', amount: rows.reduce((sum, row) => sum + num(row.cash_total), 0) },
    { method: 'card', amount: rows.reduce((sum, row) => sum + num(row.card_total), 0) },
    { method: 'wallet', amount: rows.reduce((sum, row) => sum + num(row.wallet_total), 0) }
  ]
  return {
    branchId: branch.id,
    branchName: branch.name,
    currency: branch.currency,
    date,
    sales,
    collected: collectedOf(rows, payments),
    deliveryCommission: payloadTotal(rows, COMMISSION_PAYLOAD_FIELD),
    orders,
    cancelledOrders: rows.reduce((sum, row) => sum + num(row.cancelled_orders), 0),
    cancelledAmount: rows.reduce((sum, row) => sum + num(row.cancelled_amount), 0),
    averageOrder: orders ? sales / orders : 0,
    payments,
    items: mergeItems(rows),
    expenses: mergeExpenses(rows),
    expenseTotal: rows.reduce((sum, row) => sum + num(row.expenses_total), 0),
    discounts: sumSent(rows, 'discounts_total'),
    // الطاولات والدليفري لحظية، فبناخد آخر ساعة مش مجموع اليوم
    openTables: latest ? num(latest.open_tables) : 0,
    runningDelivery: latest ? num(latest.running_delivery) : 0,
    previousSales,
    returns: collectReturns(rows),
    hours: rows
      .map((row) => ({
        label: hourLabel(row.bucket_hour),
        orders: num(row.orders_count),
        sales: num(row.sales_total)
      }))
      .filter((point) => point.label),
    // مفيش صف لكل طلب في المخطط ده؛ الأرقام مجمّعة بالساعة
    recentOrders: [] as OrderRow[],
    drawer: null,
    purchases
  }
}

export const supabaseSource: DashboardSource = {
  meta: {
    label: 'Supabase · قراءة فقط',
    isDemo: false,
    note: 'الأرقام جاية من قاعدة البيانات مباشرة، ملخص كل ساعة لكل فرع.',
    hasOrderRows: false
  },

  async loadBranches() {
    const rows = await branchRows()
    return rows.map(toBranch)
  },

  async loadDays(branchIds) {
    if (!branchIds.length) return []
    const since = shiftDay(localDayKey(), -60)
    const { data, error } = await client()
      .from('hourly_summaries')
      .select('branch_id,business_date')
      .in('branch_id', branchIds)
      .gte('business_date', since)
      .order('business_date', { ascending: false })
      .limit(5000)
    if (error) throw new Error(error.message)

    const seen = new Map<string, Set<string>>()
    for (const row of (data ?? []) as SummaryRow[]) {
      const branchId = text(row.branch_id)
      const date = text(row.business_date).slice(0, 10)
      if (!branchId || !date) continue
      const set = seen.get(branchId) ?? new Set<string>()
      set.add(date)
      seen.set(branchId, set)
    }

    const today = localDayKey()
    const days: BusinessDay[] = []
    for (const [branchId, dates] of seen) {
      const sorted = [...dates].sort((a, b) => (a < b ? 1 : -1))
      sorted.forEach((date, index) => {
        days.push({
          id: `${branchId}-${date}`,
          branchId,
          number: 100 - index,
          date,
          openedAt: `${date}T00:00:00`,
          closedAt: date === today ? null : `${date}T23:59:59`,
          status: date === today ? 'open' : 'closed'
        })
      })
    }
    return days.sort((a, b) => (a.date < b.date ? 1 : a.date > b.date ? -1 : 0))
  },

  async loadDay(branchIds, date): Promise<DayData> {
    const branches = (await branchRows()).map(toBranch).filter((branch) => branchIds.includes(branch.id))
    const previousDate = shiftDay(date, -1)
    const [rows, previousRows, purchases] = await Promise.all([
      summariesFor(branchIds, date),
      summariesFor(branchIds, previousDate),
      purchasesFor(branchIds, date)
    ])
    return {
      date,
      branches: branches.map((branch) => {
        const branchRowsToday = rows.filter((row) => text(row.branch_id) === branch.id)
        const previous = previousRows.filter((row) => text(row.branch_id) === branch.id)
        const previousSales = previous.length
          ? previous.reduce((sum, row) => sum + num(row.sales_total), 0)
          : null
        return buildBranchDay(branch, date, branchRowsToday, previousSales, purchases.get(branch.id) ?? null)
      })
    }
  },

  async loadTrend(branchIds, endDate, days): Promise<TrendPoint[]> {
    if (!branchIds.length) return []
    const start = shiftDay(endDate, -(days - 1))
    const { data, error } = await client()
      .from('hourly_summaries')
      .select('branch_id,business_date,sales_total')
      .in('branch_id', branchIds)
      .gte('business_date', start)
      .lte('business_date', endDate)
    if (error) throw new Error(error.message)

    const currencyByBranch = new Map<string, CurrencyCode>()
    for (const branch of (await branchRows()).map(toBranch)) currencyByBranch.set(branch.id, branch.currency)

    const totals = new Map<string, TrendPoint>()
    for (const row of (data ?? []) as SummaryRow[]) {
      const branchId = text(row.branch_id)
      const date = text(row.business_date).slice(0, 10)
      const key = `${branchId}|${date}`
      const current = totals.get(key) ?? {
        date,
        branchId,
        currency: currencyByBranch.get(branchId) ?? 'EGP',
        sales: 0
      }
      current.sales += num(row.sales_total)
      totals.set(key, current)
    }
    return [...totals.values()].sort((a, b) => (a.date < b.date ? -1 : 1))
  },

  async loadTodayOps(branchIds): Promise<BranchOps[]> {
    if (!branchIds.length) return []
    const branches = (await branchRows()).map(toBranch).filter((branch) => branchIds.includes(branch.id))
    const today = localDayKey()
    const [{ data: staffData }, { data: attendanceData }] = await Promise.all([
      client().from('staff').select('*').in('branch_id', branchIds).eq('is_active', true).limit(500),
      client().from('attendance').select('*').in('branch_id', branchIds).eq('work_date', today).limit(2000)
    ])
    const staff = (staffData ?? []) as Row[]
    const attendance = (attendanceData ?? []) as Row[]

    return branches.map((branch) => ({
      branchId: branch.id,
      branchName: branch.name,
      currency: branch.currency,
      date: today,
      calendarDate: today,
      isOpen: branch.isOpen,
      opensAt: branch.opensAt,
      closesAt: branch.closesAt,
      drawer: null,
      staff: staff
        .filter((member) => text(member.branch_id) === branch.id)
        .map((member) => {
          const record = attendance.find((row) => text(row.staff_id) === text(member.id))
          const checkIn = record ? text(record.check_in_at) : ''
          const checkOut = record ? text(record.check_out_at) : ''
          return {
            id: text(member.id),
            name: text(member.name) || 'موظف',
            role: text(member.role),
            checkedIn: Boolean(checkIn),
            checkInAt: checkIn || null,
            checkOutAt: checkOut || null,
            status: record ? text(record.status) : '',
            lateMinutes: record ? num(record.late_minutes) : 0
          }
        })
    }))
  },

  async requestSync(branchIds) {
    if (!branchIds.length) return { requested: 0, supported: true }
    let requested = 0
    for (const branchId of branchIds) {
      const { error } = await client().rpc('request_branch_sync', { p_branch_id: branchId })
      if (!error) requested += 1
    }
    return { requested, supported: true }
  },

  async loadInventory(branchIds): Promise<InventoryRow[]> {
    // مفيش جداول مخزون في مخطط لوحة المالك لحد دلوقتي
    if (!branchIds.length) return []
    return []
  }
}
