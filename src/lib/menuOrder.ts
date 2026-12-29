import { supabase } from './supabase'
import { resolveMenuSlug } from './menu'
import type { CartLine, OrderCategory } from './order'
import { normalizePhone } from './phone'

export { isPhoneNumber, normalizePhone } from './phone'

/** صفحة المنيو للطلب: نفس منيو الطاولة، وزيه أرقام المطعم وأنواع الطلب */
export interface MenuOrderInfo {
  ok: boolean
  /** العنوان الحالي للفرع، لما الرابط اللي معانا يكون قديم */
  slug?: string
  revision?: number
  updated_at?: string
  currency?: string
  note?: string | null
  shop_name?: string
  branch_name?: string
  /** أرقام المطعم اللي اتكتبت في إدارة المنيو. بتتعرض للعميل لو الكاشير ما ردش */
  contact_mobile?: string | null
  contact_landline?: string | null
  /** بعد كام دقيقة من غير رد، العميل يتقاله يتصل */
  response_minutes?: number
  ttl_seconds?: number
  kinds?: string[]
  categories?: OrderCategory[]
  error?: string
}

export type MenuOrderKind = 'delivery' | 'takeaway'

export type MenuOrderState = 'pending' | 'accepted' | 'refused' | 'expired'

export interface MenuOrderSubmitResult {
  ok: boolean
  order_id?: string
  client_key?: string
  kind?: MenuOrderKind
  total?: number
  service_amount?: number
  tax_amount?: number
  currency?: string
  expires_at?: string
  shop_name?: string
  branch_name?: string
  contact_mobile?: string | null
  contact_landline?: string | null
  response_minutes?: number
  error?: string
  price_changed?: boolean
  offline?: boolean
}

export interface MenuOrderStatus {
  ok: boolean
  status?: MenuOrderState
  kind?: MenuOrderKind
  total?: number
  currency?: string
  app_order_no?: string | null
  ready_minutes?: number | null
  ready_at?: string | null
  /** الدقايق الباقية للجاهزية محسوبة على السيرفر، عشان العداد يفضل صح بعد أي تحديث */
  ready_left_minutes?: number | null
  refuse_code?: string | null
  created_at?: string
  expires_at?: string
  decided_at?: string | null
  error?: string
}

/** رابط الطلب: #/menu/<slug>/order — نفس السلاج اللي على كود QR */
export function menuOrderSlugFromHash(): string {
  const match = window.location.hash.match(/^#\/menu\/([A-Za-z0-9-]+)\/order/i)
  return match ? match[1].toLowerCase() : ''
}

export function isMenuOrderHash(): boolean {
  return Boolean(menuOrderSlugFromHash())
}

export async function loadMenuOrder(slug: string): Promise<MenuOrderInfo> {
  if (!supabase) return { ok: false, error: 'المنيو مش متاح دلوقتي.' }
  const { data, error } = await supabase.rpc('public_menu_order', { p_slug: slug })
  if (error) return { ok: false, error: 'المنيو مش متاح دلوقتي.' }

  const info = (data ?? { ok: false }) as MenuOrderInfo
  if (info.ok) return info

  // رابط قديم؟ بنجيب عنوان الفرع الحالي، والصفحة بتكمل بيه عشان الطلب يتبعت صح
  const target = await resolveMenuSlug(slug)
  if (target && target !== slug) {
    const retry = await supabase.rpc('public_menu_order', { p_slug: target })
    const fresh = (retry.data ?? null) as MenuOrderInfo | null
    if (!retry.error && fresh?.ok) return { ...fresh, slug: target }
  }

  return info
}

const networkError = (error: { message?: string; code?: string } | null): boolean => {
  if (!error) return false
  if (typeof navigator !== 'undefined' && navigator.onLine === false) return true
  if (error.code) return false
  return /fetch|network|load failed|timed? ?out|abort|offline/i.test(error.message ?? '')
}

const offlineNow = () => typeof navigator !== 'undefined' && navigator.onLine === false

export async function submitMenuOrder(input: {
  slug: string
  lines: CartLine[]
  kind: MenuOrderKind
  name: string
  phone: string
  address: string
  note: string
  expectedTotal: number
}): Promise<MenuOrderSubmitResult> {
  if (!supabase) return { ok: false, offline: true, error: 'الصفحة مش متاحة دلوقتي.' }
  if (offlineNow()) return { ok: false, offline: true, error: 'النت واقف عندك.' }
  const items = input.lines.map((line) => ({
    item_id: line.item_id,
    variant_id: line.variant_id,
    qty: line.qty,
    note: line.note.trim() ? line.note.trim() : null
  }))
  try {
    const { data, error } = await supabase.rpc('submit_menu_order', {
      p_slug: input.slug,
      p_items: items,
      p_kind: input.kind,
      p_name: input.name.trim(),
      p_phone: normalizePhone(input.phone),
      p_address: input.kind === 'delivery' ? input.address.trim() : null,
      p_note: input.note.trim() ? input.note.trim() : null,
      p_expected_total: input.expectedTotal
    })
    if (error) {
      const offline = networkError(error)
      return { ok: false, offline, error: offline ? 'النت واقف عندك.' : 'الطلب مابعتش.' }
    }
    return (data ?? { ok: false }) as MenuOrderSubmitResult
  } catch {
    return { ok: false, offline: true, error: 'النت واقف عندك.' }
  }
}

export async function menuOrderStatus(orderId: string, clientKey: string): Promise<MenuOrderStatus> {
  if (!supabase) return { ok: false }
  const { data, error } = await supabase.rpc('menu_order_status', {
    p_order_id: orderId,
    p_client_key: clientKey
  })
  if (error) return { ok: false }
  return (data ?? { ok: false }) as MenuOrderStatus
}

/** الرقم اللي بيتعرض للعميل: الموبايل الأول، ولو مش مكتوب الأرضي */
export function contactLine(mobile?: string | null, landline?: string | null): string {
  return String(mobile || '').trim() || String(landline || '').trim()
}
