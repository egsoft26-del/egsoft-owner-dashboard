/**
 * إعدادات المشروع: رابط Supabase والمفتاح المنشور.
 *
 * المصدر الأول هو ملف `config.json` اللي بيتحط جنب `index.html` وقت الرفع،
 * والاحتياطي هو متغيرات البناء (VITE_...). الفرق إن الملف بيتقرا وقت التشغيل:
 * ترفع الموقع على استضافة جديدة، تعدّل فيه سطرين، وخلاص — من غير build جديد
 * ومن غير ما تلمس كود. ولو الملف مش موجود (أو فاضي) الموقع بيمشي على متغيرات
 * البناء زي الأول، فالمشروع الحالي ما بيتغيّرش عنه حاجة.
 */

export type SiteConfig = {
  supabaseUrl: string
  supabasePublishableKey: string
  turnstileSiteKey: string
  /** منين جت الإعدادات فعلاً — بيتعرض في شاشة الإعداد لو المشروع مش متوصّل. */
  source: 'config.json' | 'env' | 'none'
}

const text = (value: unknown): string => String(value ?? '').trim()

const EMPTY: SiteConfig = { supabaseUrl: '', supabasePublishableKey: '', turnstileSiteKey: '', source: 'none' }

let current: SiteConfig = EMPTY

export const siteConfig = (): SiteConfig => current

const fromEnv = (): SiteConfig => {
  const url = text(import.meta.env.VITE_SUPABASE_URL)
  const key = text(import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY)
  return {
    supabaseUrl: url,
    supabasePublishableKey: key,
    turnstileSiteKey: text(import.meta.env.VITE_TURNSTILE_SITE_KEY),
    source: url && key ? 'env' : 'none'
  }
}

// بنقرا الملف بنفس أسماء متغيرات البناء كمان، عشان اللي بيحط الإعدادات يكتب
// نفس الأسماء اللي يعرفها من قبل.
const fromFile = (raw: Record<string, unknown>): SiteConfig => {
  const url = text(raw.supabaseUrl ?? raw.VITE_SUPABASE_URL)
  const key = text(raw.supabasePublishableKey ?? raw.VITE_SUPABASE_PUBLISHABLE_KEY)
  return {
    supabaseUrl: url,
    supabasePublishableKey: key,
    turnstileSiteKey: text(raw.turnstileSiteKey ?? raw.VITE_TURNSTILE_SITE_KEY),
    source: url && key ? 'config.json' : 'none'
  }
}

export const loadSiteConfig = async (): Promise<SiteConfig> => {
  const fallback = fromEnv()
  let file: SiteConfig = EMPTY
  try {
    // ملف الإعدادات دايمًا في جذر الموقع، مش جنب المسار الحالي (صفحة /order/xxx مثلًا)
    const address = new URL('../config.json', import.meta.url).toString()
    const response = await fetch(address, { cache: 'no-store' })
    if (response.ok) {
      const raw = (await response.json()) as Record<string, unknown>
      if (raw && typeof raw === 'object') file = fromFile(raw)
    }
  } catch {
    // مفيش ملف أو الشبكة رفضت: بنكمل بمتغيرات البناء
  }
  current = {
    supabaseUrl: file.supabaseUrl || fallback.supabaseUrl,
    supabasePublishableKey: file.supabasePublishableKey || fallback.supabasePublishableKey,
    turnstileSiteKey: file.turnstileSiteKey || fallback.turnstileSiteKey,
    source: file.source !== 'none' ? 'config.json' : fallback.source
  }
  return current
}
