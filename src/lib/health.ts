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

/**
 * حالة الجهاز من ناحية الاتصال.
 * - online: الفرع رفع في الفترة الأخيرة، أو رفع بعد آخر طلب تحديث.
 * - offline: عدّى وقت معقول من غير رفع، أو طلبنا منه يرفع وماوصلش حاجة.
 * - never: عمره ما رفع ولا مرة، فمفيش «آخر رفع» نقوله.
 */
export type DeviceState = 'online' | 'offline' | 'never'

/** نتيجة آخر محاولة تحديث لفرع: امتى طلبنا، وهل وصل رفع بعده. */
export interface RefreshCheck {
  branchId: string
  /** وقت ما بعتنا طلب الرفع */
  requestedAt: number
  /** هل وصل رفع جديد بعد الطلب */
  arrived: boolean
}

export function deviceState(health: BranchHealth, check?: RefreshCheck): DeviceState {
  if (health.state === 'never') return 'never'
  const last = health.lastSeenAt ? Date.parse(health.lastSeenAt) : Number.NaN
  // طلبنا منه يرفع وماوصلش حاجة: الجهاز مش متصل، مهما كان آخر رفع قريب
  if (check && !check.arrived && (!Number.isFinite(last) || last <= check.requestedAt)) return 'offline'
  if (health.state === 'stale') return 'offline'
  return 'online'
}

export function deviceLabel(state: DeviceState): string {
  return state === 'online' ? 'الجهاز متصل' : 'الجهاز مش متصل'
}

/** نتيجة التحديث لفرع واحد: وصل رفع جديد ولا لأ، وآخر رفع، وحالة الجهاز. */
export interface RefreshVerdict extends BranchHealth {
  arrived: boolean
}

/**
 * بيقارن قايمة الفروع قبل طلب الرفع وبعده. الفرع اللي `last_seen_at` بتاعه
 * اتغيّر = وصل منه رفع فعلاً. اللي ما اتغيّرش = ماوصلش حاجة، والجهاز مش متصل.
 */
export function refreshVerdict(
  before: Branch[],
  after: Branch[],
  requestedAt: number
): RefreshVerdict[] {
  return before.map((branch) => {
    const fresh = after.find((item) => item.id === branch.id) ?? branch
    const arrived = (fresh.lastSeenAt ?? '') !== (branch.lastSeenAt ?? '') && Boolean(fresh.lastSeenAt)
    const health = branchHealth(fresh, Date.now())
    return {
      ...health,
      arrived,
      state: arrived ? 'live' : health.state
    }
  })
}
