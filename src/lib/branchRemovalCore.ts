/**
 * إزالة فرع من حساب المالك: الكلام اللي بيتكتب في شاشة التأكيد.
 *
 * الشاشة بتحكي للمالك حالة الجهاز قبل ما يشيل الفرع، لأن النتيجة مختلفة:
 *   • جهاز لسه بيرفع: الفرع هيختفي من حسابه بس، والجهاز هيفضل يرفع.
 *   • جهاز بطل يرفع: الفرع ميت، وبياناته بتتشال لوحدها بعد 60 يوم.
 *   • فرع عمره ما رفع: مفيش بيانات عليه أصلاً.
 *
 * الحد (ساعتين) هو نفسه اللي الموقع بيحسب بيه «الفرع مش بيرفع» في شاشة
 * الفروع (lib/health.ts)، عشان الشاشة ما تقولش حاجة والموقع يقول عكسها.
 */

export const REMOVAL_STALE_MINUTES = 120

export type RemovalState = 'live' | 'stale' | 'never'

export interface RemovalInfo {
  state: RemovalState
  /** دقايق من آخر رفع، null لو الفرع عمره ما رفع */
  minutes: number | null
}

export function removalInfo(lastSeenAt: string | null, now: number = Date.now()): RemovalInfo {
  const stamp = lastSeenAt ? new Date(lastSeenAt).getTime() : Number.NaN
  if (!Number.isFinite(stamp)) return { state: 'never', minutes: null }
  const minutes = Math.max(0, Math.floor((now - stamp) / 60000))
  return { state: minutes >= REMOVAL_STALE_MINUTES ? 'stale' : 'live', minutes }
}

/** نص التأكيد. ago = المدة منسّقة بالعربي («20 دقيقة»، «3 أيام»). */
export function removalNote(state: RemovalState, ago: string): string {
  if (state === 'live') {
    return `الجهاز لسه بيرفع دلوقتي، آخر رفع قبل ${ago}. الفرع هيختفي من حسابك، والجهاز هيفضل يرفع عادي وبياناته تفضل في القاعدة.`
  }
  if (state === 'stale') {
    return `الجهاز مش بيرفع من ${ago}. الفرع هيختفي من حسابك على طول، وبياناته بتتشال لوحدها بعد 60 يوم من آخر رفع.`
  }
  return 'الفرع ده عمره ما رفع ولا مرة، فمفيش بيانات عليه. مش هيظهر في حسابك تاني.'
}

/** نص الشاشة بعد الإزالة. */
export function removalDoneNote(name: string, deviceLive: boolean): string {
  if (deviceLive) {
    return `«${name}» اتشال من حسابك. الجهاز لسه بيرفع، فهيفضل يرفع لحد ما تقفله أو تشيل التطبيق، والبيانات تفضل في القاعدة.`
  }
  return `«${name}» اتشال من حسابك. مش هيظهر تاني إلا لو رجّعته بكود المطعم وكود الفرع.`
}
