import type {
  BranchDay,
  CurrencyCode,
  ExpenseLine,
  PaymentMethod,
  PaymentSplit,
  ReturnRecord,
  SoldItem,
  TrendPoint
} from '../data/types'

export interface DayTotals {
  sales: number
  /** المحصّل لمجموعة الفروع. null لو فرع واحد على الأقل لسه مش بيبعت الرقم */
  collected: number | null
  /** عمولة الدليفري لمجموعة الفروع. null لو مش مبعوتة */
  deliveryCommission: number | null
  orders: number
  cancelledOrders: number
  cancelledAmount: number
  averageOrder: number
  expenseTotal: number
  openTables: number
  runningDelivery: number
}

/**
 * تجميع أرقام مجموعة فروع.
 * لازم كل الفروع هنا بنفس العملة: مفيش أي جمع بين عملتين في التطبيق.
 */
export function dayTotals(days: BranchDay[]): DayTotals {
  const sales = days.reduce((sum, day) => sum + day.sales, 0)
  const orders = days.reduce((sum, day) => sum + day.orders, 0)
  // مفيش جمع جزئي: لو فرع مش بيبعت المحصّل، مجموع الفروع يبقى غير معروف مش أقل من الحقيقة
  const collectedValues = days.map((day) => day.collected)
  const collected =
    collectedValues.length && collectedValues.every((value) => value !== null)
      ? (collectedValues as number[]).reduce((sum, value) => sum + value, 0)
      : null
  const commissionValues = days.map((day) => day.deliveryCommission)
  const deliveryCommission =
    commissionValues.length && commissionValues.every((value) => value !== null)
      ? (commissionValues as number[]).reduce((sum, value) => sum + value, 0)
      : null
  return {
    sales,
    collected,
    deliveryCommission,
    orders,
    cancelledOrders: days.reduce((sum, day) => sum + day.cancelledOrders, 0),
    cancelledAmount: days.reduce((sum, day) => sum + day.cancelledAmount, 0),
    averageOrder: orders ? sales / orders : 0,
    expenseTotal: days.reduce((sum, day) => sum + day.expenseTotal, 0),
    openTables: days.reduce((sum, day) => sum + day.openTables, 0),
    runningDelivery: days.reduce((sum, day) => sum + day.runningDelivery, 0)
  }
}

const METHODS: PaymentMethod[] = ['cash', 'card', 'wallet']

export function mergePayments(days: BranchDay[]): PaymentSplit[] {
  return METHODS.map((method) => ({
    method,
    amount: days.reduce(
      (sum, day) => sum + (day.payments.find((payment) => payment.method === method)?.amount ?? 0),
      0
    )
  }))
}

/**
 * ترتيب الأصناف: الأكتر عددًا الأول، ولو العدد متساوي بالاسم أبجديًا
 * (بالعربي) عشان الترتيب يبقى ثابت ومش بيتغيّر بين تحميل وتحميل.
 */
export function byQuantity(a: SoldItem, b: SoldItem): number {
  if (b.quantity !== a.quantity) return b.quantity - a.quantity
  return a.name.localeCompare(b.name, 'ar')
}

/** مفتاح توحيد اسم الصنف: المسافات الزيادة وحالة الحروف ما تفرّقش صنف واحد لصنفين. */
export function itemKey(name: string): string {
  return name.trim().replace(/\s+/g, ' ').toLocaleLowerCase('ar')
}

export function mergeItems(days: BranchDay[]): SoldItem[] {
  const map = new Map<string, SoldItem>()
  for (const day of days) {
    for (const item of day.items) {
      const key = itemKey(item.name)
      const current = map.get(key) ?? { name: item.name.trim(), category: item.category, quantity: 0, revenue: 0 }
      current.quantity += item.quantity
      current.revenue += item.revenue
      if (!current.category && item.category) current.category = item.category
      map.set(key, current)
    }
  }
  return [...map.values()].sort(byQuantity)
}

export function mergeExpenses(days: BranchDay[]): ExpenseLine[] {
  const map = new Map<string, ExpenseLine>()
  for (const day of days) {
    for (const line of day.expenses) {
      const current = map.get(line.category) ?? { category: line.category, amount: 0 }
      current.amount += line.amount
      map.set(line.category, current)
    }
  }
  return [...map.values()].sort((a, b) => b.amount - a.amount)
}

export function mergeReturns(days: BranchDay[]): ReturnRecord[] {
  return days
    .flatMap((day) => day.returns)
    .sort((a, b) => (a.at < b.at ? 1 : a.at > b.at ? -1 : 0))
}

/** سلسلة المبيعات اليومية لعملة واحدة فقط. */
export function salesSeries(points: TrendPoint[], currency: CurrencyCode): { date: string; sales: number }[] {
  const map = new Map<string, number>()
  for (const point of points) {
    if (point.currency !== currency) continue
    map.set(point.date, (map.get(point.date) ?? 0) + point.sales)
  }
  return [...map.entries()]
    .sort((a, b) => (a[0] < b[0] ? -1 : 1))
    .map(([date, sales]) => ({ date, sales }))
}

export function sumSales(series: { sales: number }[]): number {
  return series.reduce((sum, point) => sum + point.sales, 0)
}

export function growth(current: number, previous: number | null): number | null {
  if (previous === null || previous <= 0) return null
  return ((current - previous) / previous) * 100
}

export function previousDaySales(days: BranchDay[]): number | null {
  const values = days.map((day) => day.previousSales)
  if (values.some((value) => value === null)) return null
  return (values as number[]).reduce((sum, value) => sum + value, 0)
}
