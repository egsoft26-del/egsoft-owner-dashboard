/**
 * الراوت بيتحسب من العنوان لوحده، من غير أي مكتبة ومن غير أي طلب شبكة.
 *
 * قاعدة واحدة مهمة: لوحة المالك ليها عنوان واحد بس (#/owner) ومعروف للمالك
 * لوحده. الجذر وأي عنوان تاني مش معروف بيروح لصفحة العميل — مش للوجين.
 * العميل اللي على تليفونه متسجل عليه طاولة (أو عنده طلب محفوظ) الجذر
 * بيوَدّيه على طول على صفحة الطاولة بتاعته.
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

/** آخر طاولة اتفتحت على الجهاز — عشان الجذر يفتحها من تاني. */
export const LAST_TABLE_KEY = 'egsoft-last-table'
/** آخر منيو اتفتح على الجهاز. */
export const LAST_MENU_KEY = 'egsoft-last-menu'

/** بادئة الطلب المحفوظ على الجهاز (نفس البادئة اللي في صفحة الطاولة). */
export const ORDER_STORE_PREFIX = 'egsoft-table-order:'

/** أقل حاجة محتاجينها من التخزين — عشان الاختبار يمشي من غير متصفح. */
export interface LocalStore {
  length: number
  key(index: number): string | null
  getItem(key: string): string | null
}

export interface Resolution {
  route: PublicRoute
  /** عنوان المفروض نستبدل بيه الحالي (بدون ما نضيف خطوة في زر الرجوع). */
  redirect?: string
}

const MENU_SLUG = /^[a-z0-9-]+$/i
const TABLE_TOKEN = /^[a-z0-9]+$/i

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

/** عناوين الجذر: اللي بتفتح لما حد يكتب الدومين لوحده أو يفتح الأيقونة. */
const ROOT_HASHES = new Set(['', '#', '#/', '#/home'])

/**
 * آخر طاولة اتعرفت على الجهاز: أحدث طلب محفوظ، وإلا آخر طاولة اتفتحت.
 * بنقرا الاتنين عشان الجهاز اللي فتح الطاولة وما طلبش لسه يرجع لنفس الطاولة.
 */
export function lastTableToken(store: LocalStore | null): string {
  if (!store) return ''
  let bestToken = ''
  let bestAt = -1
  for (let i = 0; i < store.length; i += 1) {
    const key = store.key(i)
    if (!key || !key.startsWith(ORDER_STORE_PREFIX)) continue
    const token = key.slice(ORDER_STORE_PREFIX.length)
    if (!TABLE_TOKEN.test(token)) continue
    let at = 0
    try {
      const raw = store.getItem(key)
      const parsed = raw ? (JSON.parse(raw) as { savedAt?: number }) : null
      at = Number(parsed?.savedAt ?? 0) || 0
    } catch {
      at = 0
    }
    if (bestAt < 0 || at > bestAt) {
      bestAt = at
      bestToken = token
    }
  }
  if (bestToken) return bestToken.toLowerCase()
  const remembered = store.getItem(LAST_TABLE_KEY) ?? ''
  return TABLE_TOKEN.test(remembered) ? remembered.toLowerCase() : ''
}

export function lastMenuSlug(store: LocalStore | null): string {
  if (!store) return ''
  const remembered = store.getItem(LAST_MENU_KEY) ?? ''
  return MENU_SLUG.test(remembered) ? remembered.toLowerCase() : ''
}

/**
 * الصفحة اللي العنوان بيفتحها. مفيش حالة بترجّع لوحة المالك غير #/owner نفسه،
 * وأي عنوان تاني مش معروف بيروح لصفحة العميل.
 */
export function resolveRoute(hash: string, store: LocalStore | null): Resolution {
  if (hashComplaintToken(hash)) return { route: { kind: 'complaint' } }
  const table = hashTableToken(hash)
  if (table) return { route: { kind: 'table', slug: table } }
  const order = hashMenuOrderSlug(hash)
  if (order) return { route: { kind: 'menu-order', slug: order } }
  const slug = hashMenuSlug(hash)
  if (slug) return { route: { kind: 'menu', slug } }
  if (isOwnerHash(hash)) return { route: { kind: 'owner' } }
  if (!ROOT_HASHES.has(hash)) {
    // عنوان غريب: العميل مايشوفش لوحة المالك مهما كتب في العنوان
    return { route: { kind: 'home' } }
  }
  const lastTable = lastTableToken(store)
  if (lastTable) {
    return { route: { kind: 'table', slug: lastTable }, redirect: `#/t/${lastTable}` }
  }
  const lastMenu = lastMenuSlug(store)
  if (lastMenu) {
    return { route: { kind: 'menu', slug: lastMenu }, redirect: `#/menu/${lastMenu}` }
  }
  return { route: { kind: 'home' } }
}
