import { supabase } from './supabase'
import { readSession } from './session'

/**
 * عنوان الموقع على النت.
 *
 * روابط المنيو وأكواد الطاولات وروابط الدليفري كلها بتتبني من صف واحد في
 * app_settings اسمه public_site_url. المشروع الجديد ما بيعرفش عنوان موقعه،
 * فالملف اللي بيبني المشروع بيسيبه فاضي — والأكواد بتطلع من غير رابط.
 *
 * أول ما المالك يدخل، الموقع بيقوله عنوانه من المتصفح. لو الموقع انتقل على
 * عنوان جديد، أول دخول بعده بيحدّث الصف. النداء رخيص وبيرجع من غير ما يكتب
 * حاجة لو العنوان هو هو.
 */
export const ensurePublicSiteUrl = async (): Promise<void> => {
  const session = readSession()
  if (!supabase || !session) return
  const origin = window.location.origin
  if (!/^https?:\/\//i.test(origin)) return
  try {
    await supabase.rpc('dashboard_set_public_site_url', { p_token: session.token, p_url: origin })
  } catch {
    // مش مشكلة: الأكواد بتطلع من غير رابط لحد أول دخول ناجح بعده
  }
}
