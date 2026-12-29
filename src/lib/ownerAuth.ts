import { supabase } from './supabase'

/**
 * حساب المالك على الموقع: التسجيل، الدخول، وربط المطعم.
 *
 * كلمة السر عمرها ما بتتخزن في المتصفح. اللي بيرجع من السيرفر توكن جلسة،
 * وهو اللي بيتحفظ في sessionStorage (شوف lib/session.ts).
 *
 * الإيميل وكلمة السر بيدخلوا Supabase Auth في التسجيل وفي استرجاع كلمة السر،
 * وحساب الموقع بينسخ بصمة كلمة السر منهم، فمفيش كلمتين سر.
 */

export interface LoginResult {
  ok?: boolean
  error?: string
  token?: string
  expires_at?: string
  username?: string | null
  email?: string | null
  shop_name?: string | null
  shop_code?: string | null
  branches?: number
  branch?: { name?: string; code?: string }
}

export interface RegisterResult {
  ok?: boolean
  error?: string
  username?: string
  email?: string
  has_shop?: boolean
  shop_name?: string | null
  shop_code?: string | null
}

export interface LinkResult {
  ok?: boolean
  error?: string
  /** 'shop' = كود مطعم فتح كل فروعه، 'branch' = كود فرع فتح الفرع ده بس */
  scope?: 'shop' | 'branch'
  shop_name?: string
  shop_code?: string
  branch?: { id: string; name: string; code: string | null; currency: string }
  branches?: Array<{ id: string; name: string; code: string | null; currency: string }>
}

export interface BranchRow {
  id: string
  name: string
  code: string | null
  currency: string
}

/** رسايل الأخطاء الجاية من Postgres بالإنجليزي بتتحول لعربي واضح. */
export function plainRpcError(message: string): string {
  if (/Could not find the function|does not exist|schema cache/i.test(message)) {
    return 'الحاجة دي لسه مش متظبطة على السيرفر. حدّث الصفحة، ولو فضلت، كلّم صاحب النظام.'
  }
  if (/permission denied for function owner_register/i.test(message)) {
    return (
      'مشروع Supabase لسه بيطلب تأكيد الإيميل، فالحساب مش بيتعمل. قفل الخيار ده الأول: ' +
      'Authentication → Sign In / Providers → Email → Confirm email = Off، وبعدها اعمل الحساب تاني.'
    )
  }
  if (/rate limit|too many|محاولات كتير/i.test(message)) return 'محاولات كتير في وقت قصير. استنى شوية وجرّب تاني.'
  if (/JWT|token|الجلسة/i.test(message)) return 'الجلسة انتهت. سجّل دخول تاني.'
  return message
}

async function rpc<T>(name: string, args: Record<string, unknown>): Promise<{ data?: T; error?: string }> {
  if (!supabase) return { error: 'إعدادات Supabase ناقصة على الموقع.' }
  const { data, error } = await supabase.rpc(name, args)
  if (error) return { error: plainRpcError(error.message) }
  return { data: (data ?? undefined) as T | undefined }
}

export async function loginOwner(identifier: string, password: string): Promise<LoginResult> {
  const { data, error } = await rpc<LoginResult>('dashboard_login_owner', {
    p_username: identifier.trim(),
    p_password: password
  })
  if (error) return { ok: false, error }
  return data ?? { ok: false, error: 'مقدرناش ندخّلك. جرّب تاني.' }
}

export async function loginBranch(code: string, password: string): Promise<LoginResult> {
  const { data, error } = await rpc<LoginResult>('dashboard_login_branch', {
    p_code: code.trim(),
    p_password: password
  })
  if (error) return { ok: false, error }
  return data ?? { ok: false, error: 'مقدرناش ندخّلك. جرّب تاني.' }
}

/**
 * بعد ما Supabase Auth يعمل الحساب: بنعمل حساب الموقع بنفس الاسم.
 * p_password بتروح للاستلام بس (لو الاسم كان مستخدم قبل كده من جهاز فرع)،
 * والبصمة اللي بتتخزن هي بصمة Auth نفسها.
 */
export async function registerOwner(input: {
  fullName: string
  mobile: string
  username: string
  password: string
}): Promise<RegisterResult> {
  const { data, error } = await rpc<RegisterResult>('owner_register', {
    p_full_name: input.fullName.trim(),
    p_mobile: input.mobile.trim(),
    p_username: input.username.trim(),
    p_password: input.password
  })
  if (error) return { ok: false, error }
  return data ?? { ok: false, error: 'مقدرناش نعمل الحساب.' }
}

/** بعد تغيير كلمة السر من الإيميل: بننسخ البصمة الجديدة على حساب الموقع. */
export async function syncOwnerPassword(): Promise<{ ok: boolean; accounts?: number; error?: string }> {
  const { data, error } = await rpc<{ ok?: boolean; accounts?: number; error?: string }>(
    'owner_sync_password',
    {}
  )
  if (error) return { ok: false, error }
  return { ok: Boolean(data?.ok), accounts: data?.accounts, error: data?.error }
}

/** ربط الحساب بمطعم بكود المطعم — بعد التسجيل مباشرة (جلسة Auth). */
export async function linkRestaurant(code: string): Promise<LinkResult> {
  const { data, error } = await rpc<LinkResult>('owner_link_restaurant', { p_code: code.trim() })
  if (error) return { ok: false, error }
  return data ?? { ok: false, error: 'مقدرناش نربط المطعم.' }
}

/** تغيير كلمة السر من داخل اللوحة: الحالية + الجديدة. */
export async function changeOwnerPassword(
  token: string,
  current: string,
  next: string
): Promise<{ ok: boolean; error?: string }> {
  const { data, error } = await rpc<{ ok?: boolean; error?: string }>('dashboard_change_password', {
    p_token: token,
    p_current: current,
    p_new: next
  })
  if (error) return { ok: false, error }
  if (!data?.ok) return { ok: false, error: data?.error ?? 'مقدرناش نغيّر كلمة السر.' }
  return { ok: true }
}

/** إضافة فرع بكودين: كود المطعم + كود الفرع. */
export async function linkBranchFromSession(
  token: string,
  shopCode: string,
  branchCode: string
): Promise<LinkResult> {
  const { data, error } = await rpc<LinkResult>('dashboard_link_branch', {
    p_token: token,
    p_shop_code: shopCode.trim(),
    p_branch_code: branchCode.trim()
  })
  if (error) return { ok: false, error }
  return data ?? { ok: false, error: 'مقدرناش نضيف الفرع.' }
}

export interface RemoveBranchResult {
  ok?: boolean
  error?: string
  branch_id?: string
  branch_name?: string
  branch_code?: string | null
  last_seen_at?: string | null
  /** آخر رفع أقل من ساعتين: الجهاز لسه شغال */
  device_live?: boolean
  /** عدد الفروع اللي فضلت على الحساب بعد الإزالة */
  branches?: number
}

/** إزالة فرع من حساب المالك: بيختفي من الحساب، والبيانات بتفضل مكانها. */
export async function removeBranchFromSession(
  token: string,
  branchId: string
): Promise<RemoveBranchResult> {
  try {
    const { data, error } = await rpc<RemoveBranchResult>('dashboard_remove_branch', {
      p_token: token,
      p_branch_id: branchId
    })
    if (error) return { ok: false, error }
    return data ?? { ok: false, error: 'مقدرناش نشيل الفرع.' }
  } catch {
    // النت قطع أو السيرفر مش رادّ: الرسالة الإنجليزي مالهاش لازمة على الشاشة
    return { ok: false, error: 'مقدرناش نوصل للسيرفر. اتأكد من النت وجرّب تاني.' }
  }
}

/** نفس الربط من جوه اللوحة (جلسة الموقع). */
export async function linkRestaurantFromSession(token: string, code: string): Promise<LinkResult> {
  const { data, error } = await rpc<LinkResult>('dashboard_link_restaurant', {
    p_token: token,
    p_code: code.trim()
  })
  if (error) return { ok: false, error }
  return data ?? { ok: false, error: 'مقدرناش نربط المطعم.' }
}

export interface ResetRequestResult {
  ok?: boolean
  error?: string
  no_device?: boolean
  request_id?: string
  existing?: boolean
  branch_name?: string
  device_label?: string | null
  expires_at?: string
}

/** طلب استعادة كلمة السر: بيروح للجهاز الرئيسي بتاع المطعم، مش إيميل. */
export async function requestPasswordReset(identifier: string): Promise<ResetRequestResult> {
  const { data, error } = await rpc<ResetRequestResult>('owner_reset_request', {
    p_identifier: identifier.trim()
  })
  if (error) return { ok: false, error }
  return data ?? { ok: false, error: 'مقدرناش نبعت الطلب.' }
}

/** حالة الطلب: لسه مستني، ولا الجهاز غيّر كلمة السر. */
export async function resetRequestState(
  requestId: string
): Promise<{ ok: boolean; state?: string; error?: string }> {
  const { data, error } = await rpc<{ ok?: boolean; state?: string; error?: string }>('owner_reset_state', {
    p_request_id: requestId
  })
  if (error) return { ok: false, error }
  return { ok: Boolean(data?.ok), state: data?.state, error: data?.error }
}

/** جلسة Auth بتتفتح كمان لو كلمة السر واحدة، عشان صفحة صاحب النظام. */
export async function signInForAdmin(email: string, password: string): Promise<void> {
  if (!supabase || !email) return
  try {
    await supabase.auth.signInWithPassword({ email, password })
  } catch {
    // كلمة سر حساب الموقع ممكن تكون مختلفة عن حساب Auth؛ اللوحة بتشتغل عادي
  }
}
