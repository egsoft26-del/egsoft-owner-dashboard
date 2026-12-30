// مصدر البيانات لجلسة الموقع (اسم مستخدم أو كود فرع).
// الجلسة توكن في قاعدة البيانات، والقراءة كلها بتمر بدوال الموقع اللي بتتأكد من
// التوكن وترجّع فروع الجلسة بس. نفس واجهة DashboardSource، فالشاشات ما بتعرفش.

import { supabase } from '../../lib/supabase'
import { clearSession, readSession } from '../../lib/session'
import { localDayKey } from '../../lib/format'
import { buildBranchDay, shiftDay, toBranch, type SummaryRow } from './source'
import type {
  Branch,
  BranchDay,
  BranchOps,
  BusinessDay,
  CurrencyCode,
  DashboardSource,
  DayData,
  InventoryRow,
  TrendPoint
} from '../types'

type Row = Record<string, unknown>

const text = (value: unknown): string => (typeof value === 'string' ? value : '')
const num = (value: unknown): number => {
  const parsed = Number(value)
  return Number.isFinite(parsed) ? parsed : 0
}

function client() {
  if (!supabase) throw new Error('إعدادات Supabase غير مكتملة.')
  return supabase
}

// جلسة انتهت؟ بنمسحها وبنرجّع المستخدم لشاشة الدخول مرة واحدة.
let signedOut = false
function endSession() {
  clearSession()
  if (signedOut) return
  signedOut = true
  window.location.reload()
}

async function call<T>(name: string, args: Record<string, unknown> = {}): Promise<T> {
  const session = readSession()
  if (!session) {
    endSession()
    throw new Error('الجلسة انتهت، سجّل دخول تاني.')
  }
  const { data, error } = await client().rpc(name, { p_token: session.token, ...args })
  if (error) {
    // 28000 = الجلسة مش موجودة أو انتهت
    if (error.code === '28000' || /الجلسة/.test(error.message)) {
      endSession()
      throw new Error('الجلسة انتهت، سجّل دخول تاني.')
    }
    throw new Error(error.message)
  }
  return data as T
}

// الفروع بتتقرا مع كل تحميل؛ كاش قصير عشان الشاشة ما تطلبها أربع مرات في نفس اللحظة.
let branchCache: { at: number; rows: Branch[] } | null = null

export function invalidateTokenBranches(): void {
  branchCache = null
}

async function loadBranchList(): Promise<Branch[]> {
  if (branchCache && Date.now() - branchCache.at < 15000) return branchCache.rows
  const rows = await call<Row[]>('dashboard_branches')
  const list = (rows ?? []).map(toBranch)
  branchCache = { at: Date.now(), rows: list }
  return list
}

function toBusinessDays(rows: Row[], today: string): BusinessDay[] {
  const seen = new Map<string, Set<string>>()
  for (const row of rows) {
    const branchId = text(row.branch_id)
    const date = text(row.business_date).slice(0, 10)
    if (!branchId || !date) continue
    const set = seen.get(branchId) ?? new Set<string>()
    set.add(date)
    seen.set(branchId, set)
  }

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
}

export const tokenSource: DashboardSource = {
  meta: {
    label: 'Supabase · حساب المالك',
    isDemo: false,
    note: 'الأرقام جاية من قاعدة البيانات مباشرة، ملخص كل ساعة لكل فرع في حسابك.',
    hasOrderRows: false
  },

  async loadBranches() {
    return loadBranchList()
  },

  async loadDays(branchIds) {
    if (!branchIds.length) return []
    const rows = await call<Row[]>('dashboard_days', {
      p_branch_ids: branchIds,
      p_since: shiftDay(localDayKey(), -60)
    })
    return toBusinessDays(rows ?? [], localDayKey())
  },

  async loadDay(branchIds, date): Promise<DayData> {
    const [branches, rows, previousRows] = await Promise.all([
      loadBranchList(),
      call<SummaryRow[]>('dashboard_day', { p_branch_ids: branchIds, p_date: date }),
      call<SummaryRow[]>('dashboard_day', { p_branch_ids: branchIds, p_date: shiftDay(date, -1) })
    ])
    const scoped = branches.filter((branch) => branchIds.includes(branch.id))
    const today = rows ?? []
    const previous = previousRows ?? []
    return {
      date,
      branches: scoped.map((branch) => {
        const branchRowsToday = today.filter((row) => text(row.branch_id) === branch.id)
        const previousBranchRows = previous.filter((row) => text(row.branch_id) === branch.id)
        const previousSales = previousBranchRows.length
          ? previousBranchRows.reduce((sum, row) => sum + num(row.sales_total), 0)
          : null
        // المشتريات بتيجي مع نفس صفوف اليوم من dashboard_day. مفيش صف مشتريات = null
        // (يعني «الفرع لسه ما رفعش»)، مش صفر.
        const purchasesRow = branchRowsToday.find((row) => row.purchases_total !== null && row.purchases_total !== undefined)
        const purchases = purchasesRow
          ? {
              raw: num(purchasesRow.purchases_raw),
              other: num(purchasesRow.purchases_other),
              total: num(purchasesRow.purchases_total),
              lines: num(purchasesRow.purchases_lines),
              cashTotal: purchasesRow.purchases_cash === null || purchasesRow.purchases_cash === undefined ? null : num(purchasesRow.purchases_cash),
              updatedAt: null
            }
          : null
        return buildBranchDay(branch, date, branchRowsToday, previousSales, purchases)
      })
    }
  },

  async loadTrend(branchIds, endDate, days): Promise<TrendPoint[]> {
    if (!branchIds.length) return []
    const start = shiftDay(endDate, -(days - 1))
    const [branches, rows] = await Promise.all([
      loadBranchList(),
      call<Row[]>('dashboard_trend', { p_branch_ids: branchIds, p_start: start, p_end: endDate })
    ])
    const currencyByBranch = new Map<string, CurrencyCode>()
    for (const branch of branches) currencyByBranch.set(branch.id, branch.currency)

    const totals = new Map<string, TrendPoint>()
    for (const row of rows ?? []) {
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
    const today = localDayKey()
    const [branches, payload] = await Promise.all([
      loadBranchList(),
      call<{ staff?: Row[]; attendance?: Row[]; drawer?: Row[] }>('dashboard_ops', {
        p_branch_ids: branchIds,
        p_work_date: today
      })
    ])
    const staff = payload?.staff ?? []
    const attendance = payload?.attendance ?? []
    // الدرج: صف واحد لكل فرع في اليوم. مفيش صف = الفرع ما بعتش، مش إن مفيش درج.
    const drawers = payload?.drawer ?? []

    return branches
      .filter((branch) => branchIds.includes(branch.id))
      .map((branch) => ({
        branchId: branch.id,
        branchName: branch.name,
        currency: branch.currency,
        date: today,
        calendarDate: today,
        isOpen: branch.isOpen,
        opensAt: branch.opensAt,
        closesAt: branch.closesAt,
        drawer: (() => {
          const row = drawers.find((item) => text(item.branch_id) === branch.id)
          if (!row) return null
          return {
            expected: num(row.expected),
            counted: num(row.counted),
            openedAt: text(row.opened_at),
            closedAt: text(row.closed_at) || null,
            isClosed: Boolean(text(row.closed_at))
          }
        })(),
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
    const result = await call<{ requested?: number }>('dashboard_request_sync', {
      p_branch_ids: branchIds
    })
    invalidateTokenBranches()
    return { requested: num(result?.requested), supported: true }
  },

  async loadInventory(branchIds): Promise<InventoryRow[]> {
    // مفيش جداول مخزون في مخطط لوحة المالك لحد دلوقتي
    if (!branchIds.length) return []
    return []
  }
}

export type { BranchDay }
