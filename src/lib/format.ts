import type { CurrencyCode } from '../data/types'

export const CURRENCY_SYMBOL: Record<string, string> = {
  EGP: 'ج.م',
  SAR: 'ر.س'
}

export const CURRENCY_NAME: Record<string, string> = {
  EGP: 'الجنيه المصري',
  SAR: 'الريال السعودي'
}

export const CURRENCY_COUNTRY: Record<string, string> = {
  EGP: 'مصر',
  SAR: 'السعودية'
}

const currencyKey = (currency: CurrencyCode): string => String(currency ?? '').trim().toUpperCase()

/** رمز العملة العربي لو معروف، وأي كود تاني بيتعرض زي ما هو مكتوب. */
export function currencySymbol(currency: CurrencyCode): string {
  const code = currencyKey(currency)
  return CURRENCY_SYMBOL[code] ?? (code || 'ج.م')
}

export function currencyName(currency: CurrencyCode): string {
  const code = currencyKey(currency)
  return CURRENCY_NAME[code] ?? code
}

export function currencyCountry(currency: CurrencyCode): string {
  const code = currencyKey(currency)
  return CURRENCY_COUNTRY[code] ?? code
}

const intFormat = new Intl.NumberFormat('en-US', { maximumFractionDigits: 0 })
const decFormat = new Intl.NumberFormat('en-US', { maximumFractionDigits: 2 })

export function formatAmount(value: number, decimals = false): string {
  if (!Number.isFinite(value)) return '0'
  return decimals ? decFormat.format(value) : intFormat.format(Math.round(value))
}

/**
 * الكمية بالوحدة اللي التطبيق بيبعتها: «120 دقيقة» لشريحة واي فاي، «3 قطعة» لصنف عادي.
 * مفيش وحدة = «مرة» زي الأول، عشان الرفع القديم ما يتكسرش.
 */
export function formatQuantity(quantity: number, unit?: string): { value: string; unit: string } {
  const clean = String(unit ?? '').trim()
  return { value: formatAmount(quantity), unit: clean || 'مرة' }
}

/** رقم + رمز العملة. العملة دايمًا جاية من الفرع، مفيش جمع بين عملتين. */
export function formatMoney(value: number, currency: CurrencyCode, decimals = false): string {
  return `${formatAmount(value, decimals)} ${currencySymbol(currency)}`
}

export function formatPercent(value: number): string {
  return `${Math.round(value)}%`
}

function asDate(value: string): Date {
  // تواريخ الأيام التشغيلية بتيجي YYYY-MM-DD، بنقراها ظهر اليوم عشان المنطقة الزمنية ما تغيّرش اليوم.
  const parsed = value.length === 10 ? new Date(`${value}T12:00:00`) : new Date(value)
  return Number.isNaN(parsed.getTime()) ? new Date() : parsed
}

const dayFormat = new Intl.DateTimeFormat('ar-EG-u-nu-latn', {
  weekday: 'long',
  day: 'numeric',
  month: 'long'
})
const shortFormat = new Intl.DateTimeFormat('ar-EG-u-nu-latn', { day: 'numeric', month: 'long' })
const weekdayFormat = new Intl.DateTimeFormat('ar-EG-u-nu-latn', { weekday: 'short' })
const timeFormat = new Intl.DateTimeFormat('ar-EG-u-nu-latn', { hour: 'numeric', minute: '2-digit' })

export function dayLabel(value: string): string {
  return dayFormat.format(asDate(value))
}

export function shortDayLabel(value: string): string {
  return shortFormat.format(asDate(value))
}

export function weekdayShort(value: string): string {
  return weekdayFormat.format(asDate(value))
}

/**
 * الساعات بين الدخول والخروج: «8 س 35 د». null لو أحد الوقتين مش موجود
 * أو الخروج قبل الدخول — يعني مفيش رقم نحسبه، مش صفر.
 */
export function formatSpan(from: string | null, to: string | null): string | null {
  if (!from || !to) return null
  const start = new Date(from).getTime()
  const end = new Date(to).getTime()
  if (!Number.isFinite(start) || !Number.isFinite(end) || end <= start) return null
  const minutes = Math.round((end - start) / 60000)
  const hours = Math.floor(minutes / 60)
  const rest = minutes % 60
  if (!hours) return `${rest} د`
  return rest ? `${hours} س ${rest} د` : `${hours} س`
}

export function timeLabel(value: string): string {
  return timeFormat.format(new Date(value))
}

/** تاريخ اليوم التشغيلي بتوقيت الفرع (افتراضيًا القاهرة). */
export function localDayKey(now: Date = new Date(), timeZone = 'Africa/Cairo'): string {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit'
  }).format(now)
}

export function addDays(dayKey: string, delta: number): string {
  const date = asDate(dayKey)
  date.setDate(date.getDate() + delta)
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`
}

export function orderKindLabel(kind: string): string {
  if (kind === 'dine_in') return 'صالة'
  if (kind === 'takeaway') return 'تيك أواي'
  if (kind === 'delivery') return 'دليفري'
  return kind
}

export function paymentLabel(method: string): string {
  if (method === 'cash') return 'كاش'
  if (method === 'card') return 'كارت'
  if (method === 'wallet') return 'محفظة'
  return method
}

/** "5 دقائق" / "ساعتين و20 دقيقة" / "3 أيام" — للمدة اللي عدّت. */
export function durationLabel(minutes: number): string {
  if (!Number.isFinite(minutes) || minutes < 1) return 'أقل من دقيقة'
  if (minutes < 60) return `${minutes} دقيقة`
  const hours = Math.floor(minutes / 60)
  const rest = minutes % 60
  if (hours < 24) return rest ? `${hours} ساعة و${rest} دقيقة` : `${hours} ساعة`
  const days = Math.floor(hours / 24)
  return days === 1 ? 'يوم' : `${days} أيام`
}
