/**
 * رقم العميل: اللي بيتكتب على كيبورد الموبايل العربي بيطلع أرقام عربية (٠١٢...)،
 * وده كان بيخلي التحقق يشوفه «مش رقم» ويمنع إرسال الطلب. بنحوّل الأرقام العربية
 * والهندية لإنجليزية، ونشيل المسافات والشرطات والأقواس، ونحوّل +20 و0020 و20
 * لصيغة 01xxxxxxxxx، فالتحقق والرفض يبقوا للحاجة اللي مش رقم فعلاً.
 */
const ARABIC_DIGITS = '٠١٢٣٤٥٦٧٨٩'
const EXTENDED_ARABIC_DIGITS = '۰۱۲۳۴۵۶۷۸۹'

export function normalizePhone(value: string): string {
  let out = String(value || '')
  for (let digit = 0; digit < 10; digit += 1) {
    out = out.split(ARABIC_DIGITS[digit]).join(String(digit)).split(EXTENDED_ARABIC_DIGITS[digit]).join(String(digit))
  }
  out = out.replace(/[^0-9+]/g, '')
  if (out.startsWith('+20')) out = '0' + out.slice(3)
  else if (out.startsWith('0020')) out = '0' + out.slice(4)
  else if (/^20\d{10}$/.test(out)) out = '0' + out.slice(2)
  else if (out.startsWith('+')) out = out.slice(1)
  return out
}

/** موبايل مصري (01xxxxxxxxx) أو رقم أرضي/دولي من 8 لـ 15 رقم بعد التحويل */
export function isPhoneNumber(value: string): boolean {
  const digits = normalizePhone(value)
  if (digits.startsWith('01')) return /^01[0125]\d{8}$/.test(digits)
  return digits.length >= 8 && digits.length <= 15
}
