// تفاصيل أوردر ملغي: الموقع بيسأل جهاز المطعم عن الأوردر، والجهاز بيرد من قاعدته.
//
// الملخص اللي بيوصل الساعة فيه سطر لكل إلغاء (رقم الفاتورة والقيمة والسبب)،
// لكن مفيش فيه أصناف ولا عميل. الأوردر نفسه عند الكاشير على جهاز المطعم،
// فالتفاصيل بتتجاب وقت الطلب: صف طلب على المشروع، الجهاز بيسأل ويرد،
// والموقع بيقرا الرد مرة واحدة (الصف بيتمسح بعدها).
//
// الأوردر اللي فترته اتقفلت وداتاه اتمسحت من الجهاز بيرجع «مش موجود»،
// والموقع بيقولها صريحة بدل ما يعرض شاشة فاضية.

import { supabase } from './supabase'
import { clearSession, readSession } from './session'
import { orderKindLabel, paymentLabel } from './format'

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
  label: string
  amount: number
}

export interface OrderDetail {
  invoiceNumber: string
  orderNumber: string
  kind: string
  kindLabel: string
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

const text = (value: unknown): string =>
  typeof value === 'string' ? value : value === null || value === undefined ? '' : String(value)

const num = (value: unknown): number => {
  const parsed = Number(value)
  return Number.isFinite(parsed) ? parsed : 0
}

const row = (value: unknown): Record<string, unknown> =>
  value && typeof value === 'object' ? (value as Record<string, unknown>) : {}

/** هل الموقع داخل بجلسة؟ التفاصيل بتتجاب بدوال الجلسة بس. */
export function canLoadOrderDetail(): boolean {
  return Boolean(supabase) && readSession() !== null
}

let signedOut = false
function endSession(): void {
  clearSession()
  if (signedOut) return
  signedOut = true
  window.location.reload()
}

async function call<T>(name: string, args: Record<string, unknown>): Promise<T> {
  if (!supabase) throw new Error('مفيش اتصال بقاعدة البيانات.')
  const session = readSession()
  if (!session) {
    endSession()
    throw new Error('الجلسة انتهت، سجّل دخول تاني.')
  }
  const { data, error } = await supabase.rpc(name, { p_token: session.token, ...args })
  if (error) {
    if (error.code === '28000' || /الجلسة/.test(error.message)) {
      endSession()
      throw new Error('الجلسة انتهت، سجّل دخول تاني.')
    }
    throw new Error(error.message)
  }
  return data as T
}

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
    kindLabel: orderKindLabel(kind),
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
      label: paymentLabel(text(payment.method)),
      amount: num(payment.amount)
    })),
    currency: text(order.currency)
  }
}

const sleep = (ms: number) => new Promise((resolve) => window.setTimeout(resolve, ms))

/**
 * الطلب كامل: بنطلب من الجهاز، وبنسأل عن الرد كل ثانيتين لحد ما يجي أو الوقت يخلص.
 * الجهاز مش بيدفع بنفسه — هو بيسأل اللوحة كل شوية، فالرد بيوصل في حدود ثواني.
 */
export async function loadOrderDetail(
  input: { branchId: string; invoiceRef: string; businessDate: string },
  options: { timeoutMs?: number; alive?: () => boolean } = {}
): Promise<OrderDetailResult> {
  const alive = options.alive ?? (() => true)
  const deadline = Date.now() + (options.timeoutMs ?? 25000)
  try {
    const asked = await call<{ ok?: boolean; request_id?: string; error?: string }>('request_order_detail', {
      p_branch_id: input.branchId,
      p_invoice_ref: input.invoiceRef,
      p_business_date: input.businessDate
    })
    if (!asked?.ok || !asked.request_id) {
      return { state: 'error', message: asked?.error || 'الطلب مابعتش.' }
    }
    const requestId = asked.request_id
    while (Date.now() < deadline) {
      if (!alive()) return { state: 'timeout' }
      await sleep(2000)
      if (!alive()) return { state: 'timeout' }
      const result = await call<{ ok?: boolean; status?: string; detail?: unknown; note?: string; error?: string }>(
        'order_detail_result',
        { p_request_id: requestId }
      )
      if (!result?.ok) return { state: 'error', message: result?.error || 'الرد ماقرأش.' }
      if (result.status === 'answered') {
        const order = parseOrderDetail(result.detail)
        return order ? { state: 'ready', order } : { state: 'error', message: 'الرد وصل ناقص. جرّب تاني.' }
      }
      if (result.status === 'not_found') return { state: 'missing', note: text(result.note) }
      if (result.status === 'expired') return { state: 'timeout' }
    }
    return { state: 'timeout' }
  } catch (error) {
    return { state: 'error', message: error instanceof Error ? error.message : 'التفاصيل ماجاتش.' }
  }
}
