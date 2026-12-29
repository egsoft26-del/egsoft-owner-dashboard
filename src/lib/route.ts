/**
 * الراوت بيتحسب من العنوان لوحده، من غير أي مكتبة ومن غير أي طلب شبكة.
 *
 * قاعدتان:
 *   1) لوحة المالك ليها عنوان واحد بس (#/owner)، ومش مربوط من أي صفحة عامة.
 *   2) الجذر ما بيخمّنش حاجة: بيوري للعميل اختياره — أنا في المطعم، ولا دليفري.
 *      مفيش تحويل تلقائي لطاولة، عشان اللي بره المحل ما يتودّاش لصفحة طاولة.
 */

export type PublicRoute =
  | { kind: 'complaint' }
  | { kind: 'table'; slug: string }
  | { kind: 'menu-order'; slug: string }
  | { kind: 'menu'; slug: string }
  | { kind: 'owner' }
  | { kind: 'home' }

/** عنوان لوحة المالك. مش مربوط من أي صفحة عامة، ومحدش بيوصله غير اللي يعرفه. */
export const OWNER_HASH = '#/owner'

/** آخر منيو اتفتح على الجهاز: بيفيد إن زرار الدليفري يفتح المحل الصح على طول. */
export const LAST_MENU_KEY = 'egsoft-last-menu'

/** رابط الدليفري/التيك أواي الثابت للفرع: نفس الرابط اللي بيتنشر على السوشيال. */
export function deliveryHash(slug: string): string {
  return slug ? `#/menu/${slug}/order` : ''
}

/** أقل حاجة محتاجينها من التخزين — عشان الاختبار يمشي من غير متصفح. */
export interface LocalStore {
  length: number
  key(index: number): string | null
  getItem(key: string): string | null
}

const MENU_SLUG = /^[a-z0-9-]+$/i

export function hashComplaintToken(hash: string): string {
  const match = hash.match(/^#\/c\/([A-Za-z0-9]+)/)
  return match ? match[1].toLowerCase() : ''
}

export function hashTableToken(hash: string): string {
  const match = hash.match(/^#\/t\/([a-z0-9]+)/i)
  return match ? match[1].toLowerCase() : ''
}

export function hashMenuOrderSlug(hash: string): string {
  const match = hash.match(/^#\/menu\/([A-Za-z0-9-]+)\/order/i)
  return match ? match[1].toLowerCase() : ''
}

export function hashMenuSlug(hash: string): string {
  // العنوان فيه شرطات (nesta-menu)، فبناخد الحروف والأرقام والشرطة
  const match = hash.match(/^#\/menu\/([A-Za-z0-9-]+)/)
  return match ? match[1].toLowerCase() : ''
}

export function isOwnerHash(hash: string): boolean {
  return hash === OWNER_HASH || hash.startsWith(OWNER_HASH + '/')
}

export function lastMenuSlug(store: LocalStore | null): string {
  if (!store) return ''
  const remembered = store.getItem(LAST_MENU_KEY) ?? ''
  return MENU_SLUG.test(remembered) ? remembered.toLowerCase() : ''
}

/**
 * الصفحة اللي العنوان بيفتحها. مفيش حالة بترجّع لوحة المالك غير #/owner نفسه،
 * والجذر وأي عنوان تاني مش معروف بيروح لصفحة العميل.
 */
export function resolveRoute(hash: string): PublicRoute {
  if (hashComplaintToken(hash)) return { kind: 'complaint' }
  const table = hashTableToken(hash)
  if (table) return { kind: 'table', slug: table }
  const order = hashMenuOrderSlug(hash)
  if (order) return { kind: 'menu-order', slug: order }
  const slug = hashMenuSlug(hash)
  if (slug) return { kind: 'menu', slug }
  if (isOwnerHash(hash)) return { kind: 'owner' }
  return { kind: 'home' }
}

// ---------------------------------------------------------------------------
// مسارات حقيقية (بدل الـ#): /table/<token>، /order/<slug>، /owner، /c/<token>.
// العنوان القديم (#/t/<token> و #/menu/<slug>/order) لسه شغال: بيتحوّل للمسار
// الجديد أول ما الصفحة تفتح، فالأكواد اللي اتطبع قبل كده ما بتبوظش.
// ---------------------------------------------------------------------------

export const OWNER_PATH = '/owner'
export const tablePath = (token: string): string => (token ? '/table/' + token : '')
export const orderPath = (slug: string): string => (slug ? '/order/' + slug : '')
export const menuPath = (slug: string): string => (slug ? '/menu/' + slug : '')
export const complaintPath = (token: string): string => (token ? '/c/' + token : '')

const TOKEN = /^[A-Za-z0-9]{4,64}$/
const SLUG = /^[A-Za-z0-9-]{1,80}$/

/** الراوت من المسار الحقيقي. أي مسار مش معروف بيرجع null (يعني مش مسار صفحة). */
export function routeFromPath(pathname: string): PublicRoute | null {
  const parts = String(pathname || '/').split('/').filter(Boolean)
  if (!parts.length) return null
  const [first, second] = parts
  if (parts.length === 1 && first.toLowerCase() === 'owner') return { kind: 'owner' }
  if (parts.length === 2) {
    if (first.toLowerCase() === 'table' && TOKEN.test(second)) return { kind: 'table', slug: second.toLowerCase() }
    if (first.toLowerCase() === 'order' && SLUG.test(second)) return { kind: 'menu-order', slug: second.toLowerCase() }
    if (first.toLowerCase() === 'menu' && SLUG.test(second)) return { kind: 'menu', slug: second.toLowerCase() }
    if (first.toLowerCase() === 'c' && TOKEN.test(second)) return { kind: 'complaint' }
  }
  return null
}

/** المسار اللي بيعبّر عن الراوت. الجذر = صفحة اختيار العميل. */
export function canonicalPath(route: PublicRoute): string {
  switch (route.kind) {
    case 'owner': return OWNER_PATH
    case 'table': return tablePath(route.slug)
    case 'menu-order': return orderPath(route.slug)
    case 'menu': return menuPath(route.slug)
    case 'complaint': return ''   // الشكوى بتفتح بتوكنها في الـhash؛ بتفضل زي ما هي
    default: return '/'
  }
}

/**
 * لو العنوان القديم بالـhash، بيرجّع المسار الجديد اللي لازم نستبدله بيه.
 * غير كده بيرجّع '' (مفيش تحويل).
 */
export function upgradeHashAddress(pathname: string, hash: string): string {
  if (routeFromPath(pathname)) return ''
  if (!hash || hash === '#') return ''
  const route = resolveRoute(hash)
  if (route.kind === 'complaint') return ''
  if (route.kind === 'home') return ''
  return canonicalPath(route)
}

// ---------------------------------------------------------------------------
// الصفحات بتقرا عنوانها من العنوان اللي في الشريط: المسار الحقيقي الأول،
// والـhash احتياطي — عشان الروابط القديمة اللي على الأكواد المطبوعة تفضل شغالة.
// ---------------------------------------------------------------------------

/** المسار الحقيقي لو العنوان مسار صفحة، وإلا null. */
export function addressRoute(pathname: string = window.location.pathname): PublicRoute | null {
  try {
    return routeFromPath(pathname)
  } catch {
    return null
  }
}

/** سلاج المنيو من العنوان: /menu/<slug> أو #/menu/<slug>. */
export function menuSlugFromAddress(
  pathname: string = window.location.pathname,
  hash: string = window.location.hash
): string {
  const route = addressRoute(pathname)
  if (route?.kind === 'menu') return route.slug
  if (route) return ''
  return hashMenuSlug(hash)
}

/** سلاج طلب الدليفري: /order/<slug> أو #/menu/<slug>/order. */
export function menuOrderSlugFromAddress(
  pathname: string = window.location.pathname,
  hash: string = window.location.hash
): string {
  const route = addressRoute(pathname)
  if (route?.kind === 'menu-order') return route.slug
  if (route) return ''
  return hashMenuOrderSlug(hash)
}

/** توكن الطاولة: /table/<token> أو #/t/<token>. */
export function tableTokenFromAddress(
  pathname: string = window.location.pathname,
  hash: string = window.location.hash
): string {
  const route = addressRoute(pathname)
  if (route?.kind === 'table') return route.slug
  if (route) return ''
  return hashTableToken(hash)
}

/** توكن الشكوى: /c/<token> أو #/c/<token>. */
export function complaintTokenFromAddress(
  pathname: string = window.location.pathname,
  hash: string = window.location.hash
): string {
  const parts = String(pathname || '/').split('/').filter(Boolean)
  if (parts.length === 2 && parts[0].toLowerCase() === 'c' && TOKEN.test(parts[1])) return parts[1].toLowerCase()
  return hashComplaintToken(hash)
}
