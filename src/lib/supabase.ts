import { createClient, type SupabaseClient } from '@supabase/supabase-js'
import type { SiteConfig } from './siteConfig'

/**
 * عميل Supabase للموقع.
 *
 * الإعدادات بقت تتقرا وقت التشغيل (lib/siteConfig.ts) قبل أول رسم للصفحة،
 * فالمتغيرين دول بيتظبطوا مرة واحدة في main.tsx عن طريق initSupabase().
 * كل الملفات بتقرا `supabase` وقت النداء، فالقيمة الجديدة بتوصلها زي ما هي.
 */
export let supabase: SupabaseClient | null = null
export let isSupabaseConfigured = false

// جلسة الإيميل بتتحفظ في sessionStorage كمان، مش localStorage: قفل التاب أو المتصفح
// بيسجّل الخروج، واللوحة ما بترجعش مفتوحة تاني لوحدها.
const authStorage = (): Storage | undefined => {
  try {
    return window.sessionStorage
  } catch {
    return undefined
  }
}

export const initSupabase = (config: SiteConfig): SupabaseClient | null => {
  isSupabaseConfigured = Boolean(config.supabaseUrl && config.supabasePublishableKey)
  supabase = isSupabaseConfigured
    ? createClient(config.supabaseUrl, config.supabasePublishableKey, {
        auth: {
          persistSession: true,
          autoRefreshToken: true,
          detectSessionInUrl: true,
          storage: authStorage()
        }
      })
    : null
  return supabase
}
