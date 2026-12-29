import { supabase } from './supabase'
import { readSession } from './session'
import { currencySymbol } from './format'

/** صنف زي ما الزائر بيشوفه. مفيش أي حاجة عن التكلفة أو المخزون هنا. */
export interface PublicMenuItem {
  name: string
  description: string | null
  price: number
  available: boolean
  image_url: string | null
  variants: { name: string; price: number; available: boolean }[]
}

export interface PublicMenuCategory {
  name: string
  description: string | null
  available: boolean
  items: PublicMenuItem[]
}

export interface PublicMenu {
  ok: boolean
  /** العنوان الحالي للفرع، لما الزائر يفتح عنوان قديم بنوديه عليه */
  slug?: string
  revision?: number
  updated_at?: string
  currency?: string
  note?: string | null
  shop_name?: string
  branch_name?: string
  categories?: PublicMenuCategory[]
  error?: string
}

export function slugFromHash(): string {
  // العنوان بقى فيه شرطات (nesta-menu)، فبناخد الحروف والأرقام والشرطة
  const match = window.location.hash.match(/^#\/menu\/([A-Za-z0-9-]+)/)
  return match ? match[1].toLowerCase() : ''
}

/**
 * العنوان الحالي للفرع لو العنوان اللي معانا قديم (alias)، وإلا نفس العنوان.
 * العنوان القديم اللي على QR مطبوع لازم يفضل يفتح المنيو.
 */
export async function resolveMenuSlug(slug: string): Promise<string> {
  if (!supabase || !slug) return slug
  const { data, error } = await supabase.rpc('menu_alias_target', { p_slug: slug })
  if (error) return slug
  const target = typeof data === 'string' ? data : ''
  return target || slug
}

export async function loadMenu(slug: string): Promise<PublicMenu> {
  if (!supabase) return { ok: false, error: 'المنيو مش متاح دلوقتي.' }
  const { data, error } = await supabase.rpc('public_menu', { p_slug: slug })
  if (error) return { ok: false, error: 'المنيو مش متاح دلوقتي.' }

  const menu = (data ?? { ok: false }) as PublicMenu
  if (menu.ok) return menu

  // عنوان قديم؟ بنجيب عنوان الفرع الحالي ونفتح بيه، والصفحة بتحدّث العنوان في الشريط
  const target = await resolveMenuSlug(slug)
  if (target && target !== slug) {
    const retry = await supabase.rpc('public_menu', { p_slug: target })
    const fresh = (retry.data ?? null) as PublicMenu | null
    if (!retry.error && fresh?.ok) return { ...fresh, slug: target }
  }

  return menu
}

export async function menuRevision(slug: string): Promise<number | null> {
  if (!supabase) return null
  const { data, error } = await supabase.rpc('public_menu_revision', { p_slug: slug })
  if (error) return null
  const result = data as { ok?: boolean; revision?: number } | null
  return result?.ok && typeof result.revision === 'number' ? result.revision : null
}

export function money(amount: number, currency: string): string {
  const symbol = currencySymbol(currency)
  const value = Number.isFinite(amount) ? amount : 0
  const text = value.toLocaleString('ar-EG-u-nu-latn', {
    minimumFractionDigits: Number.isInteger(value) ? 0 : 2,
    maximumFractionDigits: 2
  })
  return `${text} ${symbol}`
}

/**
 * السعر اللي الزائر بيشوفه جنب اسم الصنف.
 * الصنف اللي سعره الأساسي صفر وليه أحجام سعره في الأحجام، فبنكتب «من أرخص حجم»
 * بدل ما نكتب صفر جنب اسمه — الصفر ده مش سعر بيع.
 */
export function priceLabel(
  item: { price: number; variants: { price: number }[] },
  currency: string
): string {
  const base = Number(item.price) || 0
  if (base > 0) return money(base, currency)
  const variantPrices = item.variants.map((variant) => Number(variant.price) || 0).filter((price) => price > 0)
  if (variantPrices.length) return `من ${money(Math.min(...variantPrices), currency)}`
  return money(base, currency)
}

/** صف من قائمة منيوهات فروع المالك. */
export interface BranchMenuRow {
  id: string
  name: string
  menu_slug: string | null
  menu_url: string
  revision: number
  is_published: boolean
  updated_at: string | null
  items_count: number
}

export async function listBranchMenus(): Promise<{ rows: BranchMenuRow[]; error?: string }> {
  if (!supabase) return { rows: [], error: 'مفيش اتصال بقاعدة البيانات.' }
  const { data, error } = await supabase.rpc('list_branch_menus')
  if (error) return { rows: [], error: error.message }
  const rows = Array.isArray(data) ? (data as BranchMenuRow[]) : []
  return { rows }
}

export async function regenerateMenuSlug(
  branchId: string
): Promise<{ ok: boolean; menu_slug?: string; menu_url?: string; error?: string }> {
  if (!supabase) return { ok: false, error: 'مفيش اتصال بقاعدة البيانات.' }
  const { data, error } = await supabase.rpc('regenerate_menu_slug', { p_branch_id: branchId })
  if (error) return { ok: false, error: error.message }
  const result = data as { ok?: boolean; menu_slug?: string; menu_url?: string } | null
  return { ok: Boolean(result?.ok), menu_slug: result?.menu_slug, menu_url: result?.menu_url }
}

/** عنوان المنيو اللي المالك بيكتبه بنفسه: بنتأكد إنه فاضي قبل الحفظ */
export async function checkMenuSlug(slug: string): Promise<{ ok: boolean; slug?: string; error?: string }> {
  if (!supabase) return { ok: false, error: 'مفيش اتصال بقاعدة البيانات.' }
  const session = readSession()
  if (!session) return { ok: false, error: 'الجلسة انتهت، سجّل دخول تاني.' }
  const { data, error } = await supabase.rpc('dashboard_menu_slug_check', {
    p_token: session.token,
    p_slug: slug
  })
  if (error) return { ok: false, error: error.message }
  const result = data as { ok?: boolean; slug?: string; error?: string } | null
  return { ok: Boolean(result?.ok), slug: result?.slug, error: result?.error }
}

export async function saveMenuSlug(
  branchId: string,
  slug: string
): Promise<{ ok: boolean; menu_slug?: string; menu_url?: string; error?: string }> {
  if (!supabase) return { ok: false, error: 'مفيش اتصال بقاعدة البيانات.' }
  const session = readSession()
  if (!session) return { ok: false, error: 'الجلسة انتهت، سجّل دخول تاني.' }
  const { data, error } = await supabase.rpc('dashboard_set_menu_slug', {
    p_token: session.token,
    p_branch_id: branchId,
    p_slug: slug
  })
  if (error) return { ok: false, error: error.message }
  const result = data as { ok?: boolean; menu_slug?: string; menu_url?: string; error?: string } | null
  return {
    ok: Boolean(result?.ok),
    menu_slug: result?.menu_slug,
    menu_url: result?.menu_url,
    error: result?.error
  }
}
