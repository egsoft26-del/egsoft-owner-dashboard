// منطق تفاصيل الأوردر الملغي: تحويل رد الجهاز لشكل ثابت، والسؤال الدوري.
// الملف ده مالوش أي اتصال بقاعدة البيانات ولا بالجلسة، عشان يتختبر لوحده
// (scripts/order-detail.test.mjs). التوصيل الحقيقي في orderDetail.ts.
//
// قاعدة الشاشة: اللي الموقع عارفه من الملخص (رقم الفاتورة، القيمة، السبب، اللي
// ألغاه، وقت الإلغاء) بيتعرض فورًا. اللي عند الجهاز بس (الأصناف والعميل والحساب)
// بيتعرض مكانه هيكل فاضي، وبيتملى لما الرد يوصل — الشاشة عمرها ما تستنى الجهاز
// عشان تفتح.

export interface OrderDetailLine {
  name: string
  variant: string
  qty: number
  unitPrice: number
  lineTotal: number
  note: string
}

export interface OrderDetailTotals {
  subtotal: number
  discount: number
  service: number
  tax: number
  delivery: number
  wifi: number
  total: number
  paid: number
}

export interface OrderDetailPayment {
  method: string
  amount: number
}

export interface OrderDetail {
  invoiceNumber: string
  orderNumber: string
  kind: string
  tableLabel: string
  status: string
  customerName: string
  customerPhone: string
  customerAddress: string
  cashier: string
  createdAt: string
  cancelledAt: string
  cancelledBy: string
  cancelReason: string
  items: OrderDetailLine[]
  totals: OrderDetailTotals
  payments: OrderDetailPayment[]
  currency: string
}

export type OrderDetailResult =
  | { state: 'ready'; order: OrderDetail }
  | { state: 'missing'; note: string }
  | { state: 'timeout' }
  | { state: 'error'; message: string }

/** أقصى وقت بنسأل فيه الجهاز. الشاشة مفتوحة وعليها اللي الموقع عارفه طول الوقت. */
export const DEFAULT_TIMEOUT_MS = 30000

/**
 * فترات السؤال: أول سؤال بعد صفر (الجهاز ممكن يكون رد قبل ما الشاشة تفتح)،
 * وبعدها الفترة بتقرب لحد ثانيتين. الأول كان نايم ثانيتين قبل أول سؤال،
 * فحتى الرد الجاهز كان بيتأخر ثانيتين على الأقل، والسؤال نفسه كان كل ثانيتين
 * بالظبط فالرد اللي يوصل بعد السؤال بجزء من الثانية كان بيستنى باقي الثانيتين.
 */
export function pollDelay(attempt: number): number {
  const early = [0, 300, 500, 700, 1000]
  return attempt < early.length ? early[attempt] : 1000
}

export type OrderDetailPhase = 'asking' | 'waiting' | 'ready' | 'missing' | 'timeout' | 'error'

export interface OrderDetailProgress {
  phase: OrderDetailPhase
  /** الوقت اللي عدّى من لحظة الفتح */
  elapsedMs: number
  /** رقم المحاولة: 0 هو أول سؤال */
  attempt: number
}

export interface OrderDetailDeps {
  call: <T>(name: string, args: Record<string, unknown>) => Promise<T>
  now: () => number
  sleep: (ms: number) => Promise<void>
}

export interface OrderDetailOptions {
  timeoutMs?: number
  /** بترجع false لما الشاشة اتقفلت، فنسيب السؤال */
  alive?: () => boolean
  onProgress?: (progress: OrderDetailProgress) => void
  /** يتجاهل الكاش اللي في الذاكرة ويسأل الجهاز من جديد (زرار «جرّب تاني») */
  force?: boolean
}

const text = (value: unknown): string =>
  typeof value === 'string' ? value : value === null || value === undefined ? '' : String(value)

const num = (value: unknown): number => {
  const parsed = Number(value)
  return Number.isFinite(parsed) ? parsed : 0
}

const row = (value: unknown): Record<string, unknown> =>
  value && typeof value === 'object' ? (value as Record<string, unknown>) : {}

/** الرد اللي رجع من الجهاز بيتحوّل لشكل ثابت. أي حقل ناقص بياخد قيمة آمنة. */
export function parseOrderDetail(raw: unknown): OrderDetail | null {
  const body = row(raw)
  const order = row(body.order)
  if (!body.found || !order.id) return null
  const items = Array.isArray(order.items) ? (order.items as unknown[]).map(row) : []
  const payments = Array.isArray(order.payments) ? (order.payments as unknown[]).map(row) : []
  const totals = row(order.totals)
  const customer = row(order.customer)
  const kind = text(order.order_type)
  return {
    invoiceNumber: text(order.invoice_number),
    orderNumber: text(order.order_number),
    kind,
    tableLabel: text(order.table_label),
    status: text(order.status),
    customerName: text(customer.name),
    customerPhone: text(customer.phone),
    customerAddress: text(customer.address),
    cashier: text(order.cashier),
    createdAt: text(order.created_at),
    cancelledAt: text(order.cancelled_at),
    cancelledBy: text(order.cancelled_by),
    cancelReason: text(order.cancel_reason),
    items: items.map((item) => ({
      name: text(item.name) || 'صنف',
      variant: text(item.variant),
      qty: num(item.qty),
      unitPrice: num(item.unit_price),
      lineTotal: num(item.line_total),
      note: text(item.note)
    })),
    totals: {
      subtotal: num(totals.subtotal),
      discount: num(totals.discount),
      service: num(totals.service),
      tax: num(totals.tax),
      delivery: num(totals.delivery),
      wifi: num(totals.wifi),
      total: num(totals.total),
      paid: num(totals.paid)
    },
    payments: payments.map((payment) => ({
      method: text(payment.method),
      amount: num(payment.amount)
    })),
    currency: text(order.currency)
  }
}

/**
 * السؤال الكامل: طلب من الجهاز، وبعدها سؤال متكرر على الرد لحد ما يجي أو الوقت يخلص.
 * الجهاز بيسأل اللوحة كل خمس ثواني، فالرد بيوصل في حدود ثواني لو البرنامج فاتح.
 */
export async function pollOrderDetail(
  deps: OrderDetailDeps,
  input: { branchId: string; invoiceRef: string; businessDate: string },
  options: OrderDetailOptions = {}
): Promise<OrderDetailResult> {
  const alive = options.alive ?? (() => true)
  const timeoutMs = options.timeoutMs ?? DEFAULT_TIMEOUT_MS
  const started = deps.now()
  const deadline = started + timeoutMs
  const report = (phase: OrderDetailPhase, attempt: number): void => {
    options.onProgress?.({ phase, elapsedMs: Math.max(0, deps.now() - started), attempt })
  }

  try {
    report('asking', 0)
    const asked = await deps.call<{ ok?: boolean; request_id?: string; error?: string }>('request_order_detail', {
      p_branch_id: input.branchId,
      p_invoice_ref: input.invoiceRef,
      p_business_date: input.businessDate
    })
    if (!asked?.ok || !asked.request_id) {
      const result: OrderDetailResult = { state: 'error', message: asked?.error || 'الطلب مابعتش.' }
      report('error', 0)
      return result
    }
    const requestId = asked.request_id
    let attempt = 0
    while (true) {
      await deps.sleep(pollDelay(attempt))
      if (!alive()) return { state: 'timeout' }
      if (deps.now() >= deadline) break
      const result = await deps.call<{
        ok?: boolean
        status?: string
        detail?: unknown
        note?: string
        error?: string
      }>('order_detail_result', { p_request_id: requestId })
      if (!result?.ok) {
        report('error', attempt)
        return { state: 'error', message: result?.error || 'الرد ماقرأش.' }
      }
      if (result.status === 'answered') {
        const order = parseOrderDetail(result.detail)
        if (!order) {
          report('error', attempt)
          return { state: 'error', message: 'الرد وصل ناقص. جرّب تاني.' }
        }
        report('ready', attempt)
        return { state: 'ready', order }
      }
      if (result.status === 'not_found') {
        report('missing', attempt)
        return { state: 'missing', note: text(result.note) }
      }
      if (result.status === 'expired') {
        report('timeout', attempt)
        return { state: 'timeout' }
      }
      attempt += 1
      report('waiting', attempt)
    }
    report('timeout', attempt)
    return { state: 'timeout' }
  } catch (error) {
    report('error', 0)
    return { state: 'error', message: error instanceof Error ? error.message : 'التفاصيل ماجاتش.' }
  }
}
