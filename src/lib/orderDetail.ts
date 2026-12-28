// تفاصيل أوردر ملغي: الموقع بيسأل جهاز المطعم عن الأوردر، والجهاز بيرد من قاعدته.
//
// الملخص اللي بيوصل الساعة فيه سطر لكل إلغاء (رقم الفاتورة والقيمة والسبب)،
// لكن مفيش فيه أصناف ولا عميل. الأوردر نفسه عند الكاشير على جهاز المطعم،
// فالتفاصيل بتتجاب وقت الطلب: صف طلب على المشروع، الجهاز بيسأل ويرد،
// والموقع بيقرا الرد مرة واحدة (الصف بيتمسح بعدها).
//
// الأوردر اللي فترته اتقفلت وداتاه اتمسحت من الجهاز بيرجع «مش موجود»،
// والموقع بيقولها صريحة بدل ما يعرض شاشة فاضية.
//
// الملف ده هو التوصيل بس: الجلسة ودوال المشروع والكاش. منطق السؤال نفسه في
// orderDetailCore.ts عشان يتختبر من غير شبكة.

import { supabase } from './supabase'
import { clearSession, readSession } from './session'
import {
  pollOrderDetail,
  type OrderDetail,
  type OrderDetailOptions,
  type OrderDetailResult
} from './orderDetailCore'

export * from './orderDetailCore'

export interface OrderDetailInput {
  branchId: string
  invoiceRef: string
  businessDate: string
}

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

const sleep = (ms: number) => new Promise<void>((resolve) => window.setTimeout(resolve, ms))

// الرد بيتقرا مرة واحدة من المشروع (الصف بيتمسح بعدها)، فبنحتفظ بيه في الذاكرة
// عشان فتح نفس الأوردر تاني في نفس التاب يبقى فوري. الذاكرة بس: مفيش أي تخزين
// على الجهاز، وأول ما التاب يتقفل بيروح.
const cache = new Map<string, OrderDetailResult>()
const CACHE_LIMIT = 30

const key = (input: OrderDetailInput): string => `${input.branchId}|${input.businessDate}|${input.invoiceRef}`

export function peekOrderDetail(input: OrderDetailInput): OrderDetailResult | null {
  return cache.get(key(input)) ?? null
}

export function rememberOrderDetail(input: OrderDetailInput, result: OrderDetailResult): void {
  if (result.state === 'error') return
  cache.set(key(input), result)
  while (cache.size > CACHE_LIMIT) {
    const oldest = cache.keys().next().value
    if (oldest === undefined) break
    cache.delete(oldest)
  }
}

/** بيمسح الكاش — بيتنادى وقت تسجيل الخروج عشان بيانات عميل ما تفضلش في الذاكرة. */
export function clearOrderDetailCache(): void {
  cache.clear()
}

export async function loadOrderDetail(
  input: OrderDetailInput,
  options: OrderDetailOptions = {}
): Promise<OrderDetailResult> {
  const cached = options.force ? null : peekOrderDetail(input)
  if (cached) return cached
  const result = await pollOrderDetail(
    { call, now: () => Date.now(), sleep },
    input,
    options
  )
  rememberOrderDetail(input, result)
  return result
}

export type { OrderDetail, OrderDetailResult }
