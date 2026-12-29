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
