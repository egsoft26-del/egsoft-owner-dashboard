// جلسة الموقع: توكن جاي من قاعدة البيانات، بيتحفظ على الجهاز وبيفتح اللوحة.
// نوعين: حساب مالك (اسم مستخدم) بيفتح كل فروعه، أو كود فرع بيفتح الفرع ده لوحده.
// كلمة السر عمرها ما بتتحفظ هنا؛ التوكن بس.

export type SessionKind = 'owner' | 'branch'

export interface SiteSession {
  token: string
  kind: SessionKind
  /** اسم المستخدم لحساب المالك، أو اسم الفرع لجلسة الكود */
  label: string
  /** عدد الفروع اللي الجلسة بتفتحها */
  branches: number
  expiresAt: string
}

const KEY = 'egsoft.site.session'

export function readSession(): SiteSession | null {
  try {
    const raw = window.localStorage.getItem(KEY)
    if (!raw) return null
    const parsed = JSON.parse(raw) as SiteSession
    if (!parsed?.token || !parsed?.expiresAt) return null
    if (new Date(parsed.expiresAt).getTime() <= Date.now()) {
      window.localStorage.removeItem(KEY)
      return null
    }
    return parsed
  } catch {
    return null
  }
}

export function saveSession(session: SiteSession): void {
  try {
    window.localStorage.setItem(KEY, JSON.stringify(session))
  } catch {
    // مساحة ممتلئة: الجلسة هتفضل شغالة لحد ما الصفحة تتقفل
  }
}

export function clearSession(): void {
  try {
    window.localStorage.removeItem(KEY)
  } catch {
    // مفيش حاجة نقدر نعملها
  }
}

export function hasSession(): boolean {
  return readSession() !== null
}
