import type { Branch } from '../data/types'

/**
 * الفرع بيتحسب "مش بيرفع" لو عدّى أكتر من ساعتين على آخر رفع.
 * التطبيق بيرفع كل ساعة، فساعتين = رفعة فايتة + مهلة للرفعة اللي بعدها.
 */
export const STALE_AFTER_MINUTES = 120

export type BranchHealthState = 'live' | 'stale' | 'never'

export interface BranchHealth {
  branchId: string
  name: string
  state: BranchHealthState
  /** دقايق من آخر رفع، null لو عمره ما رفع */
  minutes: number | null
  lastSeenAt: string | null
}

export function branchHealth(branch: Branch, now: number = Date.now()): BranchHealth {
  const stamp = branch.lastSeenAt ? new Date(branch.lastSeenAt).getTime() : Number.NaN
  if (!Number.isFinite(stamp)) {
    return {
      branchId: branch.id,
      name: branch.name,
      state: 'never',
      minutes: null,
      lastSeenAt: null
    }
  }
  const minutes = Math.max(0, Math.floor((now - stamp) / 60000))
  return {
    branchId: branch.id,
    name: branch.name,
    state: minutes >= STALE_AFTER_MINUTES ? 'stale' : 'live',
    minutes,
    lastSeenAt: branch.lastSeenAt
  }
}

export function healthFor(branches: Branch[]): BranchHealth[] {
  return branches.map((branch) => branchHealth(branch))
}

export function hasProblem(items: BranchHealth[]): boolean {
  return items.some((item) => item.state !== 'live')
}
