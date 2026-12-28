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
  shop_name?: string
  shop_code?: string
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

/** نفس الربط من جوه اللوحة (جلسة الموقع). */
export async function linkRestaurantFromSession(token: string, code: string): Promise<LinkResult> {
  const { data, error } = await rpc<LinkResult>('dashboard_link_restaurant', {
    p_token: token,
    p_code: code.trim()
  })
  if (error) return { ok: false, error }
  return data ?? { ok: false, error: 'مقدرناش نربط المطعم.' }
}

/** إرسال كود الاسترجاع على الإيميل. بيرجع ok=true حتى لو الإيميل مش مسجل (مقصود). */
export async function requestResetCode(email: string): Promise<{ ok: boolean; error?: string }> {
  if (!supabase) return { ok: false, error: 'إعدادات Supabase ناقصة على الموقع.' }
  const { error } = await supabase.auth.resetPasswordForEmail(email.trim(), {
    redirectTo: `${window.location.origin}${window.location.pathname}`
  })
  if (error) return { ok: false, error: plainRpcError(error.message) }
  return { ok: true }
}

/** التحقق من الكود (8 أرقام) اللي وصل على الإيميل. */
export async function verifyResetCode(
  email: string,
  code: string
): Promise<{ ok: boolean; error?: string }> {
  if (!supabase) return { ok: false, error: 'إعدادات Supabase ناقصة على الموقع.' }
  const { error } = await supabase.auth.verifyOtp({
    email: email.trim(),
    token: code.trim(),
    type: 'recovery'
  })
  if (error) return { ok: false, error: 'الكود غلط أو انتهت مدته. اطلب كود جديد.' }
  return { ok: true }
}

/** كلمة السر الجديدة بعد التحقق من الكود. */
export async function setNewPassword(password: string): Promise<{ ok: boolean; error?: string }> {
  if (!supabase) return { ok: false, error: 'إعدادات Supabase ناقصة على الموقع.' }
  const { error } = await supabase.auth.updateUser({ password })
  if (error) return { ok: false, error: plainRpcError(error.message) }
  return { ok: true }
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
