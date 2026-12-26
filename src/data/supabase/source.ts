// قراءة فقط من مشروع EGSOFT على Supabase.
// ده بديل مصدر البيانات التجريبي: نفس الواجهة بالظبط، والشاشات ما بتتغيرش.
// الأعمدة هنا مبنية على schema الـ POS الحالي؛ لما تيجي جداول الرفع كل ساعة
// بيتغيّر الملف ده لوحده.

import { supabase } from '../../lib/supabase'
import type {
  Branch,
  BranchDay,
  BranchOps,
  BusinessDay,
  CurrencyCode,
  DashboardSource,
  DayData,
  InventoryRow,
  OrderRow,
  PaymentMethod,
  ReturnRecord,
  SoldItem,
  TrendPoint
} from '../types'
import { localDayKey } from '../../lib/format'

type Row = Record<string, unknown>

const num = (value: unknown): number => {
  const parsed = Number(value)
  return Number.isFinite(parsed) ? parsed : 0
}

const text = (value: unknown): string => (typeof value === 'string' ? value : '')

function client() {
  if (!supabase) throw new Error('إعدادات Supabase غير مكتملة.')
  return supabase
}

function dayKeyFrom(value: unknown): string {
  const raw = text(value)
  if (!raw) return ''
  return raw.length === 10 ? raw : localDayKey(new Date(raw))
}

async function branchRows(): Promise<{ branch: Row; restaurant: Row | null }[]> {
  const db = client()
  const { data: branches, error } = await db.from('branches').select('*').eq('is_active', true)
  if (error) throw new Error(error.message)
  const restaurantIds = [...new Set((branches ?? []).map((row: Row) => text(row.restaurant_id)))]
  const { data: restaurants } = restaurantIds.length
    ? await db.from('restaurants').select('*').in('id', restaurantIds)
    : { data: [] as Row[] }
  const byId = new Map<string, Row>((restaurants ?? []).map((row: Row) => [text(row.id), row]))
  return (branches ?? []).map((row: Row) => ({ branch: row, restaurant: byId.get(text(row.restaurant_id)) ?? null }))
}

function toBranch(branch: Row, restaurant: Row | null): Branch {
  const currency = (text(restaurant?.currency_code) || text(branch.currency_code) || 'EGP').toUpperCase()
  return {
    id: text(branch.id),
    name: text(branch.name),
    city: text(branch.address) || text(branch.city),
    currency: (currency === 'SAR' ? 'SAR' : 'EGP') as CurrencyCode,
    isOpen: false,
    opensAt: text(branch.opens_at) || '10:00',
    closesAt: text(branch.closes_at) || '02:00'
  }
}

async function branchDayFor(branch: Branch, date: string): Promise<BranchDay | null> {
  const db = client()
  const { data: days } = await db
    .from('business_days')
    .select('*')
    .eq('branch_id', branch.id)
    .gte('opened_at', `${date}T00:00:00`)
    .lte('opened_at', `${date}T23:59:59`)
    .limit(1)
  const day = (days ?? [])[0] as Row | undefined
  if (!day) return null
  const dayId = text(day.id)

  const { data: orderRows, error } = await db.from('orders').select('*').eq('business_day_id', dayId).limit(5000)
  if (error) throw new Error(error.message)
  const orders = (orderRows ?? []) as Row[]
  const ids = orders.map((order) => text(order.id))
  const [itemsResult, paymentsResult] = await Promise.all([
    ids.length
      ? db.from('order_items').select('*').in('order_id', ids).limit(20000)
      : Promise.resolve({ data: [] as Row[] }),
    ids.length
      ? db.from('order_payments').select('*').in('order_id', ids).limit(20000)
      : Promise.resolve({ data: [] as Row[] })
  ])
  const items = (itemsResult.data ?? []) as Row[]
  const payments = (paymentsResult.data ?? []) as Row[]

  const isCancelled = (order: Row) => text(order.status).toLowerCase() === 'cancelled'
  const isOpen = (order: Row) =>
    !isCancelled(order) && num(order.paid_amount) < num(order.total) - 0.01
  const paid = orders.filter((order) => !isCancelled(order) && !isOpen(order))

  const sales = paid.reduce((sum, order) => sum + num(order.total), 0)
  const paidIds = new Set(paid.map((order) => text(order.id)))

  const paymentTotals: Record<PaymentMethod, number> = { cash: 0, card: 0, wallet: 0 }
  for (const payment of payments) {
    if (!paidIds.has(text(payment.order_id))) continue
    const method = text(payment.payment_method).toLowerCase()
    if (method.includes('cash') || method.includes('نقد')) paymentTotals.cash += num(payment.amount)
    else if (method.includes('wallet') || method.includes('محفظ')) paymentTotals.wallet += num(payment.amount)
    else if (method) paymentTotals.card += num(payment.amount)
  }

  const itemMap = new Map<string, SoldItem>()
  for (const item of items) {
    if (!paidIds.has(text(item.order_id))) continue
    const name = text(item.product_name) || 'صنف غير معروف'
    const current = itemMap.get(name) ?? { name, category: '', quantity: 0, revenue: 0 }
    current.quantity += num(item.quantity)
    current.revenue += num(item.line_total)
    itemMap.set(name, current)
  }

  const cancelled = orders.filter(isCancelled)
  const open = orders.filter(isOpen)
  const returns: ReturnRecord[] = cancelled.slice(-8).map((order) => ({
    id: `${text(order.id)}-cancel`,
    kind: 'cancel',
    reference: text(order.invoice_number) || text(order.order_number) || '—',
    amount: num(order.total),
    reason: text(order.cancel_reason) || 'بدون سبب مسجل',
    by: '',
    at: text(order.created_at)
  }))

  const recentOrders: OrderRow[] = orders
    .slice()
    .sort((a, b) => (text(a.created_at) < text(b.created_at) ? 1 : -1))
    .slice(0, 6)
    .map((order) => ({
      id: text(order.id),
      number: text(order.invoice_number) || text(order.order_number) || '—',
      kind: text(order.order_type) === 'delivery' ? 'delivery' : text(order.order_type) === 'takeaway' ? 'takeaway' : 'dine_in',
      table: order.table_id ? String(order.table_id).slice(0, 4) : null,
      total: num(order.total),
      status: isCancelled(order) ? 'cancelled' : isOpen(order) ? 'open' : 'paid',
      at: text(order.created_at)
    }))

  return {
    branchId: branch.id,
    branchName: branch.name,
    currency: branch.currency,
    date,
    sales,
    orders: paid.length,
    cancelledOrders: cancelled.length,
    cancelledAmount: cancelled.reduce((sum, order) => sum + num(order.total), 0),
    averageOrder: paid.length ? sales / paid.length : 0,
    payments: [
      { method: 'cash', amount: paymentTotals.cash },
      { method: 'card', amount: paymentTotals.card },
      { method: 'wallet', amount: paymentTotals.wallet }
    ],
    items: [...itemMap.values()].sort((a, b) => b.quantity - a.quantity),
    // جدول المصروفات لسه مش موجود في قاعدة EGSOFT، فبيرجع فاضي بدل ما نعرض أرقام مخترعة.
    expenses: [],
    expenseTotal: 0,
    openTables: new Set(open.filter((order) => text(order.order_type) === 'dine_in').map((order) => order.table_id)).size,
    runningDelivery: open.filter((order) => text(order.order_type) === 'delivery').length,
    previousSales: null,
    returns,
    recentOrders,
    drawer: null
  }
}

export const supabaseSource: DashboardSource = {
  meta: {
    label: 'Supabase · قراءة فقط',
    isDemo: false,
    note: 'الأرقام جاية من قاعدة EGSOFT مباشرة.'
  },

  async loadBranches() {
    const rows = await branchRows()
    return rows.map(({ branch, restaurant }) => toBranch(branch, restaurant))
  },

  async loadDays(branchIds) {
    const db = client()
    const { data, error } = await db
      .from('business_days')
      .select('*')
      .in('branch_id', branchIds)
      .order('opened_at', { ascending: false })
      .limit(120)
    if (error) throw new Error(error.message)
    return ((data ?? []) as Row[]).map((row) => ({
      id: text(row.id),
      branchId: text(row.branch_id),
      number: num(row.business_day_number),
      date: dayKeyFrom(row.opened_at),
      openedAt: text(row.opened_at),
      closedAt: row.closed_at ? text(row.closed_at) : null,
      status: text(row.status) === 'open' ? 'open' : 'closed'
    })) as BusinessDay[]
  },

  async loadDay(branchIds, date): Promise<DayData> {
    const branches = (await this.loadBranches()).filter((branch) => branchIds.includes(branch.id))
    const days = await Promise.all(branches.map((branch) => branchDayFor(branch, date)))
    return { date, branches: days.filter((day): day is BranchDay => day !== null) }
  },

  async loadTrend(branchIds, endDate, days): Promise<TrendPoint[]> {
    const branches = (await this.loadBranches()).filter((branch) => branchIds.includes(branch.id))
    const dates: string[] = []
    for (let offset = days - 1; offset >= 0; offset -= 1) {
      const date = new Date(`${endDate}T12:00:00`)
      date.setDate(date.getDate() - offset)
      dates.push(
        `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`
      )
    }
    const points: TrendPoint[] = []
    for (const date of dates) {
      for (const branch of branches) {
        const day = await branchDayFor(branch, date)
        points.push({ date, branchId: branch.id, currency: branch.currency, sales: day?.sales ?? 0 })
      }
    }
    return points
  },

  async loadTodayOps(branchIds): Promise<BranchOps[]> {
    const db = client()
    const today = localDayKey()
    const branches = (await this.loadBranches()).filter((branch) => branchIds.includes(branch.id))
    const { data: employees } = await db.from('employees').select('*').eq('is_active', true).limit(500)
    const { data: attendance } = await db
      .from('employee_attendance')
      .select('*')
      .eq('work_date', today)
      .limit(1000)
    const employeeRows = (employees ?? []) as Row[]
    const attendanceRows = (attendance ?? []) as Row[]
    return branches.map((branch) => {
      const branchEmployees = employeeRows.filter((row) => !row.branch_id || text(row.branch_id) === branch.id)
      const ids = new Set(branchEmployees.map((row) => text(row.id)))
      const shifts = attendanceRows
        .filter((row) => ids.has(text(row.employee_id)))
        .map((row) => {
          const employee = branchEmployees.find((candidate) => text(candidate.id) === text(row.employee_id))
          return {
            id: text(row.id),
            name: text(employee?.name) || 'موظف',
            role: text(employee?.job_title),
            checkedIn: Boolean(row.check_in_at) || ['present', 'late'].includes(text(row.status)),
            checkInAt: row.check_in_at ? text(row.check_in_at) : null,
            lateMinutes: num(row.late_minutes)
          }
        })
      return {
        branchId: branch.id,
        branchName: branch.name,
        currency: branch.currency,
        date: today,
        isOpen: branch.isOpen,
        opensAt: branch.opensAt,
        closesAt: branch.closesAt,
        drawer: null,
        staff: shifts
      }
    })
  },

  async loadInventory(branchIds): Promise<InventoryRow[]> {
    const db = client()
    const branches = (await this.loadBranches()).filter((branch) => branchIds.includes(branch.id))
    const { data: items, error } = await db
      .from('inventory_items')
      .select('*')
      .eq('is_active', true)
      .limit(2000)
    if (error) throw new Error(error.message)
    const { data: movements } = await db.from('stock_movements').select('*').limit(20000)
    const totals = new Map<string, number>()
    for (const movement of (movements ?? []) as Row[]) {
      const key = text(movement.inventory_item_id)
      totals.set(key, (totals.get(key) ?? 0) + num(movement.quantity_delta))
    }
    return branches.flatMap((branch) =>
      ((items ?? []) as Row[]).map((item) => ({
        id: `${branch.id}-${text(item.id)}`,
        branchId: branch.id,
        branchName: branch.name,
        currency: branch.currency,
        name: text(item.name),
        quantity: totals.get(text(item.id)) ?? 0,
        unit: text(item.base_unit),
        reorderLevel: num(item.reorder_level)
      }))
    )
  }
}
