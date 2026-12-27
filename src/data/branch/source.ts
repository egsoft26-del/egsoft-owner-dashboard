// مصدر بيانات لجلسة فرع: كل حاجة بتيجي من دالة واحدة بالتوكن،
// والدالة دي بترجّع فرع الجلسة بس.

import { supabase } from '../../lib/supabase'
import { readBranchSession } from '../../lib/branchSession'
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
  ReturnRecord,
  SoldItem,
  StaffShift,
  TrendPoint
} from '../types'

type Row = Record<string, unknown>

interface Payload {
  session: { expires_at: string }
  branch: {
    id: string
    name: string
    code: string | null
    currency: string
    timezone: string
    opens_at: string
    closes_at: string
    is_open: boolean
    last_seen_at: string | null
  }
  shop: { name: string; code: string }
  date: string
  days: string[]
  day: {
    sales: number
    orders: number
    cancelled_orders: number
    cancelled_amount: number
    cash: number
    card: number
    wallet: number
    expenses_total: number
    returns_count: number
    returns_amount: number
    open_tables: number
    running_delivery: number
    items: { product_id?: string; id?: string; name: string; category: string; quantity: number; revenue: number }[]
    expenses: { category: string; amount: number }[]
    returns: { kind: string; reference: string; amount: number; reason: string; by: string; at: string }[]
  } | null
  previous_sales: number
  trend: { date: string; sales: number }[]
  staff: { id: string; name: string; role: string; checked_in: boolean; check_in_at: string | null; late_minutes: number }[]
}

const num = (value: unknown): number => {
  const parsed = Number(value)
  return Number.isFinite(parsed) ? parsed : 0
}

const text = (value: unknown): string => (typeof value === 'string' ? value : '')

let cache: { at: number; key: string; payload: Payload } | null = null

async function load(date: string | null): Promise<Payload> {
  const session = readBranchSession()
  if (!session || !supabase) throw new Error('مفيش جلسة فرع')
  const key = `${session.token.slice(0, 12)}|${date ?? ''}`
  if (cache && cache.key === key && Date.now() - cache.at < 4000) return cache.payload

  const { data, error } = await supabase.rpc('branch_session_data', {
    p_token: session.token,
    p_date: date
  })
  if (error) throw new Error(error.message)
  const payload = data as Payload
  cache = { at: Date.now(), key, payload }
  return payload
}

function toBranch(payload: Payload): Branch {
  const currency = text(payload.branch.currency).toUpperCase()
  return {
    id: payload.branch.id,
    name: payload.branch.name,
    city: text(payload.branch.code),
    currency: (currency === 'SAR' ? 'SAR' : 'EGP') as CurrencyCode,
    isOpen: Boolean(payload.branch.is_open),
    opensAt: text(payload.branch.opens_at).slice(0, 5) || '10:00',
    closesAt: text(payload.branch.closes_at).slice(0, 5) || '02:00',
    lastSeenAt: payload.branch.last_seen_at
  }
}

function toBranchDay(payload: Payload, branch: Branch): BranchDay {
  const day = payload.day
  const sales = num(day?.sales)
  const orders = num(day?.orders)
  const items: SoldItem[] = (day?.items ?? []).map((item) => ({
    id: text(item.product_id) || text(item.id),
    name: text(item.name) || 'صنف',
    category: text(item.category),
    quantity: num(item.quantity),
    revenue: num(item.revenue)
  }))
  const expenses: ExpenseLine[] = (day?.expenses ?? []).map((line) => ({
    category: text(line.category) || 'مصروف',
    amount: num(line.amount)
  }))
  const returns: ReturnRecord[] = (day?.returns ?? []).map((record, index) => ({
    id: `${payload.date}-${index}`,
    kind: text(record.kind) === 'refund' ? 'refund' : 'cancel',
    reference: text(record.reference) || '—',
    amount: num(record.amount),
    reason: text(record.reason),
    by: text(record.by),
    at: text(record.at)
  }))

  return {
    branchId: branch.id,
    branchName: branch.name,
    currency: branch.currency,
    date: payload.date,
    sales,
    // المصدر ده لسه مش بيقرأ المحصّل من رفع الفرع
    collected: null,
    deliveryCommission: null,
    orders,
    cancelledOrders: num(day?.cancelled_orders),
    cancelledAmount: num(day?.cancelled_amount),
    averageOrder: orders ? sales / orders : 0,
    payments: [
      { method: 'cash', amount: num(day?.cash) },
      { method: 'card', amount: num(day?.card) },
      { method: 'wallet', amount: num(day?.wallet) }
    ],
    items,
    expenses,
    expenseTotal: num(day?.expenses_total),
    openTables: num(day?.open_tables),
    runningDelivery: num(day?.running_delivery),
    previousSales: payload.previous_sales > 0 ? payload.previous_sales : null,
    returns,
    recentOrders: [],
    drawer: null
  }
}

export const branchSource: DashboardSource = {
  meta: {
    label: 'جلسة فرع · قراءة فقط',
    isDemo: false,
    note: 'انت داخل بكود الفرع، فبتشوف بيانات الفرع ده بس.',
    hasOrderRows: false
  },

  async loadBranches() {
    const payload = await load(null)
    return [toBranch(payload)]
  },

  async loadDays() {
    const payload = await load(null)
    const today = payload.date
    return payload.days.map((date, index) => ({
      id: `${payload.branch.id}-${date}`,
      branchId: payload.branch.id,
      number: 100 - index,
      date,
      openedAt: `${date}T00:00:00`,
      closedAt: date === today ? null : `${date}T23:59:59`,
      status: date === today ? 'open' : 'closed'
    })) as BusinessDay[]
  },

  async loadDay(_branchIds, date): Promise<DayData> {
    const payload = await load(date)
    const branch = toBranch(payload)
    return { date: payload.date, branches: [toBranchDay(payload, branch)] }
  },

  async loadTrend(): Promise<TrendPoint[]> {
    const payload = await load(null)
    return payload.trend.map((point) => ({
      date: point.date,
      branchId: payload.branch.id,
      currency: toBranch(payload).currency,
      sales: num(point.sales)
    }))
  },

  async loadTodayOps(): Promise<BranchOps[]> {
    const payload = await load(null)
    const branch = toBranch(payload)
    const staff: StaffShift[] = (payload.staff ?? []).map((member) => ({
      id: member.id,
      name: member.name,
      role: text(member.role),
      checkedIn: Boolean(member.checked_in),
      checkInAt: member.check_in_at,
      lateMinutes: num(member.late_minutes)
    }))
    return [
      {
        branchId: branch.id,
        branchName: branch.name,
        currency: branch.currency,
        date: payload.date,
        isOpen: branch.isOpen,
        opensAt: branch.opensAt,
        closesAt: branch.closesAt,
        drawer: null,
        staff
      }
    ]
  },

  async loadInventory(): Promise<InventoryRow[]> {
    return []
  },

  async requestSync() {
    return { requested: 0, supported: false }
  }
}

export type { Row }
