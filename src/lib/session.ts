// جلسة الموقع: توكن جاي من قاعدة البيانات، وبيعيش في تاب المتصفح بس.
// نوعين: حساب مالك (اسم مستخدم) بيفتح كل فروعه، أو كود فرع بيفتح الفرع ده لوحده.
// كلمة السر عمرها ما بتتحفظ هنا؛ التوكن بس.
//
// التخزين في sessionStorage مش localStorage: أول ما يتقفل التاب أو المتصفح،
// التوكن بيروح لوحده، فاللوحة ما بترجعش مفتوحة في المرة الجاية.

export type SessionKind = 'owner' | 'branch'

export interface SiteSession {
  token: string
  kind: SessionKind
  /** اسم المستخدم لحساب المالك، أو اسم الفرع لجلسة الكود */
  label: string
  /** عدد الفروع اللي الجلسة بتفتحها */
  branches: number
  expiresAt: string
  /** كود المطعم اللي بيفتح كل الفروع — بيظهر في «المزيد» */
  shopCode?: string
  shopName?: string
  /** إيميل الحساب: بيستخدم في استرجاع كلمة السر */
  email?: string
}

const KEY = 'egsoft.site.session'

// المتصفح ممكن يمنع التخزين (وضع خاص أو إعدادات)؛ في الحالة دي الجلسة بتفضل في الذاكرة بس.
const store = (): Storage | null => {
  try {
    return window.sessionStorage
  } catch {
    return null
  }
}

export function readSession(): SiteSession | null {
  try {
    const raw = store()?.getItem(KEY) ?? null
    if (!raw) return null
    const parsed = JSON.parse(raw) as SiteSession
    if (!parsed?.token || !parsed?.expiresAt) return null
    if (new Date(parsed.expiresAt).getTime() <= Date.now()) {
      store()?.removeItem(KEY)
      return null
    }
    return parsed
  } catch {
    return null
  }
}

export function saveSession(session: SiteSession): void {
  try {
    store()?.setItem(KEY, JSON.stringify(session))
  } catch {
    // مساحة ممتلئة: الجلسة هتفضل شغالة لحد ما الصفحة تتقفل
  }
}

export function clearSession(): void {
  try {
    store()?.removeItem(KEY)
  } catch {
    // مفيش حاجة نقدر نعملها
  }
}

export function hasSession(): boolean {
  return readSession() !== null
}
