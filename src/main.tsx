import './styles.css'
import { loadSiteConfig } from './lib/siteConfig'
import { initSupabase } from './lib/supabase'

/**
 * نقطة البداية: إعدادات المشروع بتتقرا قبل أي حاجة تلمس قاعدة البيانات.
 * المصدر الأول `config.json` اللي جنب index.html (بيتعدّل وقت الرفع من غير build)،
 * والاحتياطي متغيرات البناء. بعد كده بنبني عميل Supabase ونحمّل الواجهة.
 *
 * الترتيب مهم: ملفات الشاشات بتختار مصدر البيانات وقت تحميلها، فلازم العميل
 * يكون جاهز قبل ما تتحمّل — عشان كده التحميل هنا dynamic import.
 */
const config = await loadSiteConfig()
initSupabase(config)
await import('./render')
