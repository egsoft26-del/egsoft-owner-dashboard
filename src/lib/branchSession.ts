// جلسة الفرع على الموقع: توكن قصير العمر في sessionStorage (بيموت مع التاب).

export interface BranchSession {
  token: string
  expiresAt: string
  branchId: string
  branchName: string
  branchCode: string
  currency: string
  shopName: string
}

const STORAGE_KEY = 'egsoft.branch.session'

export function readBranchSession(): BranchSession | null {
  try {
    const raw = window.sessionStorage.getItem(STORAGE_KEY)
    if (!raw) return null
    const parsed = JSON.parse(raw) as BranchSession
    if (!parsed.token || !parsed.expiresAt) return null
    if (new Date(parsed.expiresAt).getTime() <= Date.now()) {
      window.sessionStorage.removeItem(STORAGE_KEY)
      return null
    }
    return parsed
  } catch {
    return null
  }
}

export function saveBranchSession(session: BranchSession): void {
  window.sessionStorage.setItem(STORAGE_KEY, JSON.stringify(session))
}

export function clearBranchSession(): void {
  window.sessionStorage.removeItem(STORAGE_KEY)
}
