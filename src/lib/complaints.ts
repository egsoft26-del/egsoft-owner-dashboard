import { hashComplaintToken } from './route'
import { supabase } from './supabase'
import { readSession } from './session'

/**
 * شكاوى العملاء: الصفحة العامة اللي الزائر بيفتحها من كود QR على الفاتورة،
 * وصندوق الشكاوى اللي المالك بيقرا منه على الموقع.
 *
 * الشكوى بتتخزن على مشروع Supabase بتاع اللوحة، مش على قاعدة الجهاز المحلي:
 * العميل بيفتحها من موبايله على النت، والجهاز ممكن يكون قافل.
 */

export type ComplaintReason = 'food' | 'service' | 'wait' | 'clean' | 'price' | 'other'

/** أسباب الشكوى زي ما الزائر بيشوفها. الكود هو اللي بيتخزن، والنص للعرض بس. */
export const REASON_LABELS: Record<string, string> = {
  food: 'الأكل',
  service: 'الخدمة',
  wait: 'الانتظار',
  clean: 'النظافة',
  price: 'السعر',
  other: 'حاجة تانية'
}

export const REASON_CODES: ComplaintReason[] = ['food', 'service', 'wait', 'clean', 'price', 'other']

/** تقييم من 1 لـ 5. النص جنب الوش بيفضل قصير عشان يبان على الموبايل. */
export const RATING_LABELS: Record<number, string> = {
  1: 'سيء',
  2: 'مش حلو',
  3: 'عادي',
  4: 'حلو',
  5: 'ممتاز'
}

export interface ComplaintShop {
  ok: boolean
  shop_name?: string
  branch_name?: string
  error?: string
}

export interface Complaint {
  id: string
  branch_id?: string
  branch_name?: string
  rating: number | null
  reason: string | null
  body: string | null
  phone: string | null
  created_at: string
  read_at: string | null
}

export interface ComplaintInput {
  rating: number | null
  reason: ComplaintReason | null
  body: string
  phone: string
}

/** التوكن اللي في رابط الفاتورة: #/c/<token> */
export function complaintTokenFromHash(hash: string = window.location.hash): string {
  return hashComplaintToken(hash)
}

/** اسم المكان اللي بيستقبل الزائر. بنسأل القاعدة عشان الصفحة ما تعرضش اسم غلط. */
export async function loadComplaintShop(token: string): Promise<ComplaintShop> {
  if (!supabase) return { ok: false, error: 'الصفحة مش متاحة دلوقتي.' }
  const { data, error } = await supabase.rpc('public_complaint_shop', { p_token: token })
  if (error) return { ok: false, error: 'الصفحة مش متاحة دلوقتي.' }
  return (data ?? { ok: false }) as ComplaintShop
}

export async function submitComplaint(
  token: string,
  input: ComplaintInput
): Promise<{ ok: boolean; error?: string; duplicate?: boolean }> {
  if (!supabase) return { ok: false, error: 'الصفحة مش متاحة دلوقتي.' }
  const { data, error } = await supabase.rpc('submit_complaint', {
    p_token: token,
    p_rating: input.rating,
    p_reason: input.reason,
    p_body: input.body.trim() ? input.body.trim() : null,
    p_phone: input.phone.trim() ? input.phone.trim() : null
  })
  if (error) return { ok: false, error: 'الشكوى مابعتتش. جرّب تاني.' }
  const result = (data ?? {}) as { ok?: boolean; error?: string; duplicate?: boolean }
  return { ok: Boolean(result.ok), error: result.error, duplicate: result.duplicate }
}

/** صندوق الشكاوى للمالك: كل فروعه، الأحدث الأول. */
export async function loadOwnerComplaints(
  limit = 100
): Promise<{ ok: boolean; unread: number; rows: Complaint[]; error?: string }> {
  if (!supabase) return { ok: false, unread: 0, rows: [], error: 'مفيش اتصال بقاعدة البيانات.' }
  // المالك داخل بتوكن جلسة الموقع، مش بجلسة auth: بنقرا بيه عشان الصندوق ما يقولش
  // «لازم تسجل دخول» لمالك داخل فعلًا.
  const session = readSession()
  const { data, error } = session
    ? await supabase.rpc('dashboard_complaints', { p_token: session.token, p_limit: limit })
    : await supabase.rpc('owner_complaints', { p_limit: limit })
  if (error) return { ok: false, unread: 0, rows: [], error: error.message }
  const result = (data ?? {}) as { ok?: boolean; unread?: number; rows?: Complaint[]; error?: string }
  return {
    ok: Boolean(result.ok),
    unread: Number(result.unread ?? 0),
    rows: Array.isArray(result.rows) ? result.rows : [],
    error: result.error
  }
}

/** تعليم شكوى كمقروءة. الحالة بتتخزن في القاعدة، فالتطبيق والموقع بيفضلوا متفقين. */
export async function markComplaintRead(id: string): Promise<boolean> {
  if (!supabase) return false
  const session = readSession()
  const { data, error } = session
    ? await supabase.rpc('dashboard_complaint_read', { p_token: session.token, p_complaint_id: id })
    : await supabase.rpc('owner_complaint_read', { p_complaint_id: id })
  if (error) return false
  return Boolean((data as { ok?: boolean } | null)?.ok)
}
