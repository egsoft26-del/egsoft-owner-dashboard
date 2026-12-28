import { supabase } from './supabase'

/** صنف في صفحة الطلب: فيه أرقام الصنف والحجم عشان السيرفر يتحقق منهم */
export interface OrderItem {
  id: string
  name: string
  description: string | null
  price: number
  available: boolean
  image_url: string | null
  /** نسبة الخدمة والضريبة المطبقة على الصنف في الصالة، محسوبة في البرنامج وبترفع مع المنيو */
  service_rate?: number
  tax_rate?: number
  /** نفس النسب لنوع الطلب: الدليفري والتيك أواي ليهم نسبهم في إعدادات البرنامج */
  delivery_service_rate?: number
  delivery_tax_rate?: number
  takeaway_service_rate?: number
  takeaway_tax_rate?: number
  variants: { id: string; name: string; price: number; available: boolean }[]
}

export interface OrderCategory {
  name: string
  description: string | null
  available: boolean
  items: OrderItem[]
}

export interface TableInfo {
  ok: boolean
  shop_name?: string
  branch_name?: string
  currency?: string
  note?: string | null
  updated_at?: string
  table_label?: string
  table_token?: string
  table_url?: string
  ttl_seconds?: number
  categories?: OrderCategory[]
  error?: string
}

export interface CartLine {
  key: string
  item_id: string
  variant_id: string | null
  name: string
  variant_name: string | null
  price: number
  qty: number
  /** تعليق العميل على الصنف نفسه، مش على الطلب كله */
  note: string
  /** النسب وقت الإضافة، عشان الإجمالي يتحسب زي السيرفر */
  service_rate: number
  tax_rate: number
}

export type OrderState = 'pending' | 'accepted' | 'refused' | 'expired'

export interface OrderResult {
  ok: boolean
  order_id?: string
  client_key?: string
  total?: number
  service_amount?: number
  tax_amount?: number
  currency?: string
  expires_at?: string
  table_label?: string
  error?: string
  price_changed?: boolean
  /** الشبكة نفسها وقفت، مش السيرفر رفض: العميل محتاج يعرف إن الطلب ما اتبعتش */
  offline?: boolean
}

export interface OrderStatus {
  ok: boolean
  status?: OrderState
  total?: number
  service_amount?: number
  tax_amount?: number
  /** الطاولة كان عليها أوردر قبل الطلب ده: الرفض معناه إن الإضافة مرفوضة وطلبه الأصلي زي ما هو */
  table_open?: boolean
  currency?: string
  app_order_no?: string | null
  refuse_code?: string | null
  refuse_note?: string | null
  created_at?: string
  expires_at?: string
  decided_at?: string | null
  error?: string
}

export function tableTokenFromHash(): string {
  const match = window.location.hash.match(/^#\/t\/([a-z0-9]+)/i)
  return match ? match[1].toLowerCase() : ''
}

export async function loadTable(token: string): Promise<TableInfo> {
  if (!supabase) return { ok: false, error: 'الصفحة مش متاحة دلوقتي.' }
  const { data, error } = await supabase.rpc('public_table', { p_token: token })
  if (error) return { ok: false, error: 'الصفحة مش متاحة دلوقتي.' }
  return (data ?? { ok: false }) as TableInfo
}

/**
 * الخطأ ده من الشبكة نفسها مش رفض من السيرفر: رفض السيرفر بييجي بكود،
 * وفشل الشبكة بييجي من غير كود ورسالته بتتكلم عن الاتصال.
 */
const networkError = (error: { message?: string; code?: string } | null): boolean => {
  if (!error) return false
  if (typeof navigator !== 'undefined' && navigator.onLine === false) return true
  if (error.code) return false
  return /fetch|network|load failed|timed? ?out|abort|offline/i.test(error.message ?? '')
}

const offlineNow = () => typeof navigator !== 'undefined' && navigator.onLine === false

export async function submitOrder(
  token: string,
  lines: CartLine[],
  note: string,
  expectedTotal: number
): Promise<OrderResult> {
  if (!supabase) return { ok: false, offline: true, error: 'الصفحة مش متاحة دلوقتي.' }
  // من غير ما نجرّب أصلاً لو الجهاز نفسه قافل النت: أسرع للعميل، ومفيش طلب هيمشي
  if (offlineNow()) return { ok: false, offline: true, error: 'النت واقف عندك.' }
  const items = lines.map((line) => ({
    item_id: line.item_id,
    variant_id: line.variant_id,
    qty: line.qty,
    note: line.note.trim() ? line.note.trim() : null
  }))
  try {
    const { data, error } = await supabase.rpc('submit_table_order', {
      p_token: token,
      p_items: items,
      p_note: note.trim() ? note.trim() : null,
      p_expected_total: expectedTotal
    })
    if (error) {
      const offline = networkError(error)
      return { ok: false, offline, error: offline ? 'النت واقف عندك.' : 'الطلب مابعتش.' }
    }
    return (data ?? { ok: false }) as OrderResult
  } catch {
    return { ok: false, offline: true, error: 'النت واقف عندك.' }
  }
}

export async function orderStatus(orderId: string, clientKey: string): Promise<OrderStatus> {
  if (!supabase) return { ok: false }
  const { data, error } = await supabase.rpc('table_order_status', {
    p_order_id: orderId,
    p_client_key: clientKey
  })
  if (error) return { ok: false }
  return (data ?? { ok: false }) as OrderStatus
}

/* ------------------------------ المالك ------------------------------ */

export interface DiningTableRow {
  id: string
  branch_id: string
  branch_name: string
  label: string
  qr_token: string
  is_active: boolean
  table_url: string
}

export async function listTables(): Promise<{ rows: DiningTableRow[]; error?: string }> {
  if (!supabase) return { rows: [], error: 'مفيش اتصال بقاعدة البيانات.' }
  const { data, error } = await supabase.rpc('list_dining_tables')
  if (error) return { rows: [], error: error.message }
  return { rows: Array.isArray(data) ? (data as DiningTableRow[]) : [] }
}

export async function createTable(
  branchId: string,
  label: string
): Promise<{ ok: boolean; error?: string }> {
  if (!supabase) return { ok: false, error: 'مفيش اتصال بقاعدة البيانات.' }
  const { data, error } = await supabase.rpc('create_dining_table', { p_branch_id: branchId, p_label: label })
  if (error) return { ok: false, error: error.message }
  const result = data as { ok?: boolean } | null
  return { ok: Boolean(result?.ok) }
}

export async function regenerateTableToken(id: string): Promise<{ ok: boolean; error?: string }> {
  if (!supabase) return { ok: false, error: 'مفيش اتصال بقاعدة البيانات.' }
  const { data, error } = await supabase.rpc('regenerate_table_token', { p_table_id: id })
  if (error) return { ok: false, error: error.message }
  const result = data as { ok?: boolean } | null
  return { ok: Boolean(result?.ok) }
}

export async function setTableActive(id: string, active: boolean): Promise<{ ok: boolean; error?: string }> {
  if (!supabase) return { ok: false, error: 'مفيش اتصال بقاعدة البيانات.' }
  const { data, error } = await supabase.rpc('set_dining_table_active', { p_table_id: id, p_active: active })
  if (error) return { ok: false, error: error.message }
  const result = data as { ok?: boolean } | null
  return { ok: Boolean(result?.ok) }
}
