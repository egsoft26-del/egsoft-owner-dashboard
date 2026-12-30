// مولّد البيانات التجريبية: 3 فروع، عملتين (جنيه وريال)، آخر 30 يوم.
// كل الأرقام بتتولّد بنفس البذرة لكل (فرع + يوم)، فالشاشات بتفضل ثابتة بين التحديثات.

import type {
  Branch,
  BranchDay,
  BranchOps,
  BusinessDay,
  CurrencyCode,
  Drawer,
  ExpenseLine,
  InventoryRow,
  OrderRow,
  PaymentMethod,
  ReturnRecord,
  SoldItem,
  StaffShift
} from '../types'
import { localDayKey } from '../../lib/format'

export interface MockBranchConfig {
  id: string
  name: string
  city: string
  currency: CurrencyCode
  opensAt: string
  closesAt: string
  baseOrders: number
  staff: { name: string; role: string; shift: string }[]
  expenseBase: { category: string; amount: number }[]
  inventory: { name: string; unit: string; quantity: number; reorderLevel: number }[]
}

const EGP_MENU = [
  { name: 'شاورما فراخ', category: 'ساندويتشات', price: 85 },
  { name: 'برجر لحم', category: 'ساندويتشات', price: 110 },
  { name: 'بطاطس مقلية', category: 'مقبلات', price: 40 },
  { name: 'كولا', category: 'مشروبات', price: 25 },
  { name: 'عصير مانجا', category: 'مشروبات', price: 35 },
  { name: 'بيتزا مارجريتا', category: 'بيتزا', price: 120 },
  { name: 'مشويات مشكلة', category: 'مشويات', price: 260 },
  { name: 'سمك بلطي', category: 'أسماك', price: 160 },
  { name: 'رز بلبن', category: 'حلويات', price: 30 },
  { name: 'شوربة عدس', category: 'مقبلات', price: 30 }
]

const SAR_MENU = [
  { name: 'شاورما فراخ', category: 'ساندويتشات', price: 14 },
  { name: 'برجر لحم', category: 'ساندويتشات', price: 18 },
  { name: 'بطاطس مقلية', category: 'مقبلات', price: 7 },
  { name: 'كولا', category: 'مشروبات', price: 4 },
  { name: 'عصير مانجا', category: 'مشروبات', price: 6 },
  { name: 'بيتزا مارجريتا', category: 'بيتزا', price: 20 },
  { name: 'مشويات مشكلة', category: 'مشويات', price: 45 },
  { name: 'سمك بلطي', category: 'أسماك', price: 28 },
  { name: 'رز بلبن', category: 'حلويات', price: 5 },
  { name: 'شوربة عدس', category: 'مقبلات', price: 5 }
]

export const MOCK_BRANCHES: MockBranchConfig[] = [
  {
    id: 'br-kfs',
    name: 'فرع كفر الشيخ',
    city: 'كفر الشيخ',
    currency: 'EGP',
    opensAt: '10:00',
    closesAt: '02:00',
    baseOrders: 132,
    staff: [
      { name: 'أحمد سيد', role: 'كاشير', shift: '10:00' },
      { name: 'محمود فتحي', role: 'شيف', shift: '09:45' },
      { name: 'سارة علي', role: 'ويتر', shift: '12:00' },
      { name: 'مصطفى حسن', role: 'ويتر', shift: '12:00' },
      { name: 'كريم عادل', role: 'دليفري', shift: '13:00' },
      { name: 'هدى محمد', role: 'تنظيف', shift: '11:00' }
    ],
    expenseBase: [
      { category: 'أجور يومية', amount: 1450 },
      { category: 'إيجار (حصة اليوم)', amount: 400 },
      { category: 'كهرباء ومياه', amount: 380 },
      { category: 'تغليف ومستلزمات', amount: 240 },
      { category: 'مصاريف أخرى', amount: 190 }
    ],
    inventory: [
      { name: 'فراخ', unit: 'كجم', quantity: 6, reorderLevel: 15 },
      { name: 'لحمة مفرومة', unit: 'كجم', quantity: 4, reorderLevel: 10 },
      { name: 'جبنة شيدر', unit: 'كجم', quantity: 2.5, reorderLevel: 4 },
      { name: 'خبز برجر', unit: 'قطعة', quantity: 40, reorderLevel: 60 },
      { name: 'أكياس تغليف', unit: 'قطعة', quantity: 250, reorderLevel: 500 },
      { name: 'طماطم', unit: 'كجم', quantity: 18, reorderLevel: 10 },
      { name: 'بصل', unit: 'كجم', quantity: 22, reorderLevel: 8 },
      { name: 'زيت قلي', unit: 'لتر', quantity: 12, reorderLevel: 8 },
      { name: 'كولا', unit: 'علبة', quantity: 96, reorderLevel: 48 }
    ]
  },
  {
    id: 'br-cai',
    name: 'فرع مدينة نصر',
    city: 'القاهرة',
    currency: 'EGP',
    opensAt: '11:00',
    closesAt: '03:00',
    baseOrders: 104,
    staff: [
      { name: 'عمرو خالد', role: 'مشرف', shift: '10:30' },
      { name: 'ياسمين طارق', role: 'كاشير', shift: '11:00' },
      { name: 'حسام الدين', role: 'شيف', shift: '10:45' },
      { name: 'نورا سامي', role: 'ويتر', shift: '12:00' },
      { name: 'إسلام رجب', role: 'دليفري', shift: '13:00' },
      { name: 'أيمن فؤاد', role: 'دليفري', shift: '14:00' }
    ],
    expenseBase: [
      { category: 'أجور يومية', amount: 1650 },
      { category: 'إيجار (حصة اليوم)', amount: 620 },
      { category: 'كهرباء ومياه', amount: 430 },
      { category: 'تغليف ومستلزمات', amount: 260 },
      { category: 'مصاريف أخرى', amount: 210 }
    ],
    inventory: [
      { name: 'فراخ', unit: 'كجم', quantity: 11, reorderLevel: 12 },
      { name: 'لحمة مفرومة', unit: 'كجم', quantity: 7, reorderLevel: 8 },
      { name: 'جبنة شيدر', unit: 'كجم', quantity: 3, reorderLevel: 3.5 },
      { name: 'خبز برجر', unit: 'قطعة', quantity: 120, reorderLevel: 50 },
      { name: 'أكياس تغليف', unit: 'قطعة', quantity: 380, reorderLevel: 400 },
      { name: 'طماطم', unit: 'كجم', quantity: 14, reorderLevel: 8 },
      { name: 'زيت قلي', unit: 'لتر', quantity: 9, reorderLevel: 6 }
    ]
  },
  {
    id: 'br-ruh',
    name: 'فرع الرياض - العليا',
    city: 'الرياض',
    currency: 'SAR',
    opensAt: '12:00',
    closesAt: '02:00',
    baseOrders: 108,
    staff: [
      { name: 'فهد العتيبي', role: 'مشرف', shift: '11:30' },
      { name: 'خالد الشمري', role: 'كاشير', shift: '12:00' },
      { name: 'عبدالله القحطاني', role: 'شيف', shift: '11:15' },
      { name: 'ريان الحربي', role: 'ويتر', shift: '13:00' },
      { name: 'ماجد الدوسري', role: 'دليفري', shift: '13:30' },
      { name: 'سلطان الغامدي', role: 'دليفري', shift: '14:00' }
    ],
    expenseBase: [
      { category: 'أجور يومية', amount: 980 },
      { category: 'إيجار (حصة اليوم)', amount: 1150 },
      { category: 'كهرباء ومياه', amount: 320 },
      { category: 'تغليف ومستلزمات', amount: 180 },
      { category: 'مصاريف أخرى', amount: 160 }
    ],
    inventory: [
      { name: 'فراخ', unit: 'كجم', quantity: 9, reorderLevel: 10 },
      { name: 'لحمة مفرومة', unit: 'كجم', quantity: 5, reorderLevel: 6 },
      { name: 'جبنة شيدر', unit: 'كجم', quantity: 4, reorderLevel: 3 },
      { name: 'خبز برجر', unit: 'قطعة', quantity: 90, reorderLevel: 45 },
      { name: 'أكياس تغليف', unit: 'قطعة', quantity: 210, reorderLevel: 300 },
      { name: 'طماطم', unit: 'كجم', quantity: 12, reorderLevel: 7 },
      { name: 'زيت قلي', unit: 'لتر', quantity: 7, reorderLevel: 5 }
    ]
  }
]

/* ------------------------------ أدوات عشوائية ثابتة ------------------------------ */

function hash(value: string): number {
  let h = 2166136261
  for (let i = 0; i < value.length; i += 1) {
    h ^= value.charCodeAt(i)
    h = Math.imul(h, 16777619)
  }
  return h >>> 0
}

function rng(seed: number): () => number {
  let a = seed
  return () => {
    a |= 0
    a = (a + 0x6d2b79f5) | 0
    let t = Math.imul(a ^ (a >>> 15), 1 | a)
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296
  }
}

function pick<T>(random: () => number, list: T[]): T {
  return list[Math.floor(random() * list.length) % list.length]
}

function weighted<T>(random: () => number, entries: { value: T; weight: number }[]): T {
  const total = entries.reduce((sum, entry) => sum + entry.weight, 0)
  let point = random() * total
  for (const entry of entries) {
    point -= entry.weight
    if (point <= 0) return entry.value
  }
  return entries[entries.length - 1].value
}

function parseTime(value: string): number {
  const [hours, minutes] = value.split(':').map(Number)
  return hours * 60 + minutes
}

export function businessToday(now: Date = new Date()): string {
  const key = localDayKey(now)
  // يوم تشغيلي جديد يبدأ بعد إقفال الفرع: أي وقت قبل 4 صباحًا لسه على يوم أمس.
  const cairoHour = Number(
    new Intl.DateTimeFormat('en-GB', { timeZone: 'Africa/Cairo', hour: '2-digit', hour12: false }).format(now)
  )
  if (cairoHour < 4) {
    const previous = new Date(`${key}T12:00:00`)
    previous.setDate(previous.getDate() - 1)
    return `${previous.getFullYear()}-${String(previous.getMonth() + 1).padStart(2, '0')}-${String(
      previous.getDate()
    ).padStart(2, '0')}`
  }
  return key
}

function dayDiff(from: string, to: string): number {
  const a = new Date(`${from}T12:00:00`).getTime()
  const b = new Date(`${to}T12:00:00`).getTime()
  return Math.round((b - a) / 86400000)
}

/* ------------------------------ توليد الطلبات ------------------------------ */

interface RawOrder {
  id: string
  number: string
  kind: OrderRow['kind']
  table: string | null
  total: number
  status: OrderRow['status']
  at: Date
  method: PaymentMethod
  items: { name: string; category: string; quantity: number; price: number }[]
}

function isOpenNow(config: MockBranchConfig, now: Date): boolean {
  const localTime = new Intl.DateTimeFormat('en-GB', {
    timeZone: config.currency === 'SAR' ? 'Asia/Riyadh' : 'Africa/Cairo',
    hour: '2-digit',
    minute: '2-digit',
    hour12: false
  }).format(now)
  const minutes = parseTime(localTime)
  const open = parseTime(config.opensAt)
  const close = parseTime(config.closesAt)
  return close > open ? minutes >= open && minutes < close : minutes >= open || minutes < close
}

function buildOrders(config: MockBranchConfig, date: string, today: string, now: Date): RawOrder[] {
  const random = rng(hash(`${config.id}|${date}`))
  const menu = config.currency === 'EGP' ? EGP_MENU : SAR_MENU
  const weekday = new Date(`${date}T12:00:00`).getDay()
  const weekdayFactor = [0.94, 0.9, 0.93, 0.99, 1.1, 1.22, 1.16][weekday]
  const noise = 0.9 + random() * 0.22
  const orderCount = Math.max(28, Math.round(config.baseOrders * weekdayFactor * noise))
  const openMinutes = parseTime(config.opensAt)
  const closeMinutes = parseTime(config.closesAt)
  const span = (closeMinutes <= openMinutes ? closeMinutes + 1440 : closeMinutes) - openMinutes
  const startNumber = 4000 + Math.max(0, 30 - dayDiff(date, today)) * 180

  const hourWeight = (minuteOfDay: number) => {
    const hour = (minuteOfDay / 60) % 24
    const lunch = Math.exp(-((hour - 14) ** 2) / 3.5)
    const dinner = Math.exp(-((hour - 21) ** 2) / 5)
    return 1 + 3.2 * lunch + 4.4 * dinner
  }

  const orders: RawOrder[] = []
  for (let index = 0; index < orderCount; index += 1) {
    const lineCount = weighted<number>(random, [
      { value: 1, weight: 52 },
      { value: 2, weight: 32 },
      { value: 3, weight: 16 }
    ])
    const items: RawOrder['items'] = []
    for (let line = 0; line < lineCount; line += 1) {
      const menuItem = pick(random, menu)
      if (items.some((item) => item.name === menuItem.name)) continue
      const quantity = weighted<number>(random, [
        { value: 1, weight: 74 },
        { value: 2, weight: 21 },
        { value: 3, weight: 5 }
      ])
      items.push({ ...menuItem, quantity })
    }
    if (!items.length) {
      const menuItem = pick(random, menu)
      items.push({ ...menuItem, quantity: 1 })
    }
    const total = items.reduce((sum, item) => sum + item.price * item.quantity, 0)

    // اختيار ساعة الطلب: عيّنة مرجّحة على أوقات الذروة
    let minuteOfDay = openMinutes + Math.floor(random() * span)
    for (let attempt = 0; attempt < 6; attempt += 1) {
      const candidate = openMinutes + Math.floor(random() * span)
      if (random() * 5 < hourWeight(candidate)) {
        minuteOfDay = candidate
        break
      }
    }

    const at = new Date(`${date}T00:00:00`)
    at.setMinutes(minuteOfDay)

    const kind = weighted<OrderRow['kind']>(random, [
      { value: 'dine_in', weight: 55 },
      { value: 'takeaway', weight: 25 },
      { value: 'delivery', weight: 20 }
    ])
    const method = weighted<PaymentMethod>(random, [
      { value: 'cash', weight: config.currency === 'EGP' ? 58 : 28 },
      { value: 'card', weight: config.currency === 'EGP' ? 27 : 55 },
      { value: 'wallet', weight: config.currency === 'EGP' ? 15 : 17 }
    ])
    const cancelled = random() < 0.042

    orders.push({
      id: `${config.id}-${date}-${index}`,
      number: `#${startNumber + index}`,
      kind,
      table: kind === 'dine_in' ? String(1 + Math.floor(random() * 18)) : null,
      total,
      status: cancelled ? 'cancelled' : 'paid',
      at,
      method,
      items
    })
  }

  // طلبات مفتوحة دلوقتي: تظهر في "طاولات مفتوحة" و"دليفري جاري" لليوم الحالي فقط
  if (date === today) {
    const openTables = 2 + Math.floor(random() * 3)
    const openDelivery = 1 + Math.floor(random() * 2)
    let sequence = 0
    for (let index = 0; index < openTables + openDelivery; index += 1) {
      sequence += 1
      const kind: OrderRow['kind'] = index < openTables ? 'dine_in' : 'delivery'
      const menuItem = pick(random, menu)
      const items = [{ ...menuItem, quantity: 1 + Math.floor(random() * 2) }]
      const total = items.reduce((sum, item) => sum + item.price * item.quantity, 0)
      const at = new Date(now.getTime() - Math.floor(8 + random() * 55) * 60000)
      orders.push({
        id: `${config.id}-${date}-open-${sequence}`,
        number: `#${startNumber + orderCount + sequence}`,
        kind,
        table: kind === 'dine_in' ? String(1 + Math.floor(random() * 18)) : null,
        total,
        status: 'open',
        at,
        method: 'cash',
        items
      })
    }
  }

  return orders.sort((a, b) => a.at.getTime() - b.at.getTime())
}

/* ------------------------------ تجميع يوم فرع ------------------------------ */

const dayCache = new Map<string, BranchDay>()

function emptyDrawer(config: MockBranchConfig, expected: number, random: () => number): Drawer {
  const step = config.currency === 'EGP' ? 5 : 1
  const gap = Math.round(((random() - 0.55) * (config.currency === 'EGP' ? 180 : 22)) / step) * step
  return {
    expected,
    counted: Math.max(0, expected + gap),
    openedAt: `${new Date().getFullYear()}-01-01T${config.opensAt}:00`
  }
}

export function buildBranchDay(config: MockBranchConfig, date: string, today: string, now: Date = new Date()): BranchDay {
  const cacheKey = `${config.id}|${date}|${today}`
  const cached = dayCache.get(cacheKey)
  if (cached) return cached

  const orders = buildOrders(config, date, today, now)
  const paid = orders.filter((order) => order.status === 'paid')
  const cancelled = orders.filter((order) => order.status === 'cancelled')
  const open = orders.filter((order) => order.status === 'open')

  // المحصّل = اللي اتقبض فعلًا. المسجّل = المحصّل + الفواتير اللي لسه مفتوحة.
  const collected = paid.reduce((sum, order) => sum + order.total, 0)
  const sales = collected + open.reduce((sum, order) => sum + order.total, 0)
  const paymentTotals: Record<PaymentMethod, number> = { cash: 0, card: 0, wallet: 0 }
  for (const order of paid) paymentTotals[order.method] += order.total

  const itemMap = new Map<string, SoldItem>()
  for (const order of paid) {
    for (const item of order.items) {
      const id = `mock-${item.name}`
      const current = itemMap.get(id) ?? { id, name: item.name, category: item.category, quantity: 0, revenue: 0 }
      current.quantity += item.quantity
      current.revenue += item.price * item.quantity
      itemMap.set(id, current)
    }
  }
  const items = [...itemMap.values()].sort((a, b) => b.quantity - a.quantity)

  const random = rng(hash(`${config.id}|${date}|expenses`))
  const expenses: ExpenseLine[] = config.expenseBase.map((line) => ({
    category: line.category,
    amount: Math.round(line.amount * (0.92 + random() * 0.18))
  }))
  const expenseTotal = expenses.reduce((sum, line) => sum + line.amount, 0)

  const returns: ReturnRecord[] = cancelled
    .slice(-4)
    .reverse()
    .map((order, index) => ({
      id: `${order.id}-return`,
      kind: 'cancel' as const,
      reference: order.number,
      amount: order.total,
      reason: pick(random, [
        'العميل لغى الأوردر قبل التحضير',
        'طلب مكرر بالغلط',
        'العميل استنى كتير ومشي',
        'صنف خلص قبل التحضير'
      ]),
      by: config.staff[index % config.staff.length].name,
      at: order.at.toISOString(),
      branchId: config.id,
      date
    }))
  const refundCount = Math.floor(random() * 2) + 1
  for (let index = 0; index < refundCount; index += 1) {
    const menuItem = pick(random, config.currency === 'EGP' ? EGP_MENU : SAR_MENU)
    returns.push({
      id: `${config.id}-${date}-refund-${index}`,
      kind: 'refund',
      reference: `#${4000 + Math.floor(random() * 400)}`,
      amount: menuItem.price,
      reason: pick(random, ['صنف غلط في الطلب', 'كوباية اتكسرت قبل التقديم', 'العميل رجّع صنف']),
      by: config.staff[index % config.staff.length].name,
      at: new Date(new Date(`${date}T00:00:00`).getTime() + (12 + index * 3) * 3600000).toISOString(),
      branchId: config.id,
      date
    })
  }

  const previousDate = (() => {
    const previous = new Date(`${date}T12:00:00`)
    previous.setDate(previous.getDate() - 1)
    return `${previous.getFullYear()}-${String(previous.getMonth() + 1).padStart(2, '0')}-${String(
      previous.getDate()
    ).padStart(2, '0')}`
  })()
  const previousSales =
    dayDiff(previousDate, today) <= 60
      ? buildOrders(config, previousDate, today, now)
          .filter((order) => order.status === 'paid')
          .reduce((sum, order) => sum + order.total, 0)
      : null

  const drawerRandom = rng(hash(`${config.id}|${date}|drawer`))
  const drawer = date === today ? emptyDrawer(config, paymentTotals.cash, drawerRandom) : null
  if (drawer) drawer.openedAt = `${date}T${config.opensAt}:00`

  const recentOrders: OrderRow[] = orders
    .slice(-12)
    .reverse()
    .map((order) => ({
      id: order.id,
      number: order.number,
      kind: order.kind,
      table: order.table,
      total: order.total,
      status: order.status,
      at: order.at.toISOString()
    }))

  const result: BranchDay = {
    branchId: config.id,
    branchName: config.name,
    currency: config.currency,
    date,
    sales,
    collected,
    deliveryCommission: Math.round(sales * 0.018),
    orders: paid.length,
    cancelledOrders: cancelled.length,
    cancelledAmount: cancelled.reduce((sum, order) => sum + order.total, 0),
    averageOrder: paid.length ? sales / paid.length : 0,
    payments: [
      { method: 'cash', amount: paymentTotals.cash },
      { method: 'card', amount: paymentTotals.card },
      { method: 'wallet', amount: paymentTotals.wallet }
    ],
    items,
    expenses,
    expenseTotal,
    discounts: null,
    openTables: new Set(open.filter((order) => order.kind === 'dine_in').map((order) => order.table)).size,
    runningDelivery: open.filter((order) => order.kind === 'delivery').length,
    previousSales,
    returns,
    purchases: { raw: 1850, other: 240, total: 2090, lines: 7, cashTotal: 1750, updatedAt: null },
    hours: (() => {
      const byHour = new Map<number, { orders: number; sales: number }>()
      for (const order of orders) {
        if (order.status === 'cancelled') continue
        const hour = order.at.getHours()
        const current = byHour.get(hour) ?? { orders: 0, sales: 0 }
        byHour.set(hour, { orders: current.orders + 1, sales: current.sales + order.total })
      }
      return [...byHour.entries()]
        .sort((a, b) => a[0] - b[0])
        .map(([hour, value]) => ({
          label: `${hour % 12 === 0 ? 12 : hour % 12} ${hour < 12 ? 'ص' : 'م'}`,
          orders: value.orders,
          sales: value.sales
        }))
    })(),
    recentOrders,
    drawer
  }

  dayCache.set(cacheKey, result)
  return result
}

// في البيانات التجريبية: فرعين بيرفعوا عادي، وفرع مدينة نصر متوقف عن الرفع
// من 3 ساعات عشان تشوف شكل الحالة دي قبل ما تحصل بجد.
const MOCK_LAST_SEEN_MINUTES: Record<string, number> = {
  'br-kfs': 8,
  'br-cai': 188,
  'br-ruh': 12
}

export function buildBranches(now: Date = new Date()): Branch[] {
  return MOCK_BRANCHES.map((config) => ({
    id: config.id,
    name: config.name,
    city: config.city,
    currency: config.currency,
    isOpen: isOpenNow(config, now),
    opensAt: config.opensAt,
    closesAt: config.closesAt,
    lastSeenAt: new Date(now.getTime() - MOCK_LAST_SEEN_MINUTES[config.id] * 60000).toISOString()
  }))
}

export function buildDays(config: MockBranchConfig, today: string, count = 30): BusinessDay[] {
  const days: BusinessDay[] = []
  for (let index = 0; index < count; index += 1) {
    const date = new Date(`${today}T12:00:00`)
    date.setDate(date.getDate() - index)
    const key = `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(
      date.getDate()
    ).padStart(2, '0')}`
    const isToday = key === today
    days.push({
      id: `${config.id}-${key}`,
      branchId: config.id,
      number: 100 - index,
      date: key,
      openedAt: `${key}T${config.opensAt}:00`,
      closedAt: isToday ? null : `${key}T${config.closesAt}:00`,
      status: isToday ? 'open' : 'closed'
    })
  }
  return days
}

export function buildOps(config: MockBranchConfig, today: string, now: Date = new Date()): BranchOps {
  const random = rng(hash(`${config.id}|${today}|staff`))
  const day = buildBranchDay(config, today, today, now)
  const staff: StaffShift[] = config.staff.map((member, index) => {
    const absent = random() < 0.12 && index > 1
    const shiftMinutes = parseTime(member.shift)
    const lateBy = random() < 0.25 ? 5 + Math.floor(random() * 35) : -Math.floor(random() * 8)
    const checkInMinutes = shiftMinutes + lateBy
    const checkIn = new Date(`${today}T00:00:00`)
    checkIn.setMinutes(checkInMinutes)
    const checkedIn = !absent && checkIn.getTime() <= now.getTime()
    // في البيانات التجريبية: اللي دخل بدري خرج بعد 8 ساعات، واللي لسه في نوبته مخرجش
    const checkOut = checkedIn && checkInMinutes + 480 <= now.getMinutes() + 60 * 12
      ? new Date(checkIn.getTime() + 8 * 60 * 60 * 1000)
      : null
    return {
      id: `${config.id}-emp-${index}`,
      name: member.name,
      role: member.role,
      checkedIn,
      checkInAt: checkedIn ? checkIn.toISOString() : null,
      checkOutAt: checkOut ? checkOut.toISOString() : null,
      status: absent ? 'absent' : lateBy > 0 ? 'late' : 'present',
      lateMinutes: checkedIn && lateBy > 0 ? lateBy : 0
    }
  })

  return {
    branchId: config.id,
    branchName: config.name,
    currency: config.currency,
    date: today,
    calendarDate: today,
    isOpen: isOpenNow(config, now),
    opensAt: config.opensAt,
    closesAt: config.closesAt,
    drawer: day.drawer,
    staff
  }
}

export function buildInventory(config: MockBranchConfig): InventoryRow[] {
  const random = rng(hash(`${config.id}|inventory`))
  return config.inventory.map((item, index) => {
    const drift = 1 + (random() - 0.5) * 0.12
    const quantity = Math.round(item.quantity * drift * 10) / 10
    return {
      id: `${config.id}-inv-${index}`,
      branchId: config.id,
      branchName: config.name,
      currency: config.currency,
      name: item.name,
      quantity,
      unit: item.unit,
      reorderLevel: item.reorderLevel
    }
  })
}

export function configFor(branchId: string): MockBranchConfig | undefined {
  return MOCK_BRANCHES.find((config) => config.id === branchId)
}
