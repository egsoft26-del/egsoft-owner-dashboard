import fs from 'node:fs'
import path from 'node:path'
import { defineConfig, loadEnv, type Plugin } from 'vite'
import react from '@vitejs/plugin-react'

// بناء الإنتاج لازم يكون متوصّل بقاعدة بيانات. من غير إعدادات الموقع بيفتح على
// بيانات تجريبية بدل بيانات فروع المالك، وده حصل فعلًا مرة ووصل للإنتاج.
//
// الإعدادات مصدرين: متغيرات البناء (VITE_...)، أو ملف public/config.json اللي
// بيتقرا وقت التشغيل. وجود أي واحد فيهم بيكفي، فرفع الموقع على استضافة جديدة
// وربطه بمشروع تاني مش محتاج build جديد.
const REQUIRED = ['VITE_SUPABASE_URL', 'VITE_SUPABASE_PUBLISHABLE_KEY']

const configFileHasKeys = (): boolean => {
  try {
    const raw = JSON.parse(fs.readFileSync(path.join(process.cwd(), 'public/config.json'), 'utf8')) as Record<string, unknown>
    const url = String(raw.supabaseUrl ?? raw.VITE_SUPABASE_URL ?? '').trim()
    const key = String(raw.supabasePublishableKey ?? raw.VITE_SUPABASE_PUBLISHABLE_KEY ?? '').trim()
    return Boolean(url && key)
  } catch {
    return false
  }
}

export default defineConfig(({ command, mode }) => {
  if (command === 'build') {
    const env = loadEnv(mode, process.cwd(), 'VITE_')
    const allowDemo = env.VITE_ALLOW_DEMO_BUILD === '1'
    const missing = REQUIRED.filter((key) => !env[key])
    if (missing.length && !allowDemo && !configFileHasKeys()) {
      throw new Error(
        `بناء الإنتاج محتاج ${missing.join(' و ')} في ملف .env، أو نفس القيمتين في public/config.json. ` +
          'من غيرهم الموقع بيفتح على بيانات تجريبية، مش بيانات فروع المالك. ' +
          'لو البناء التجريبي مطلوب بالسؤال ده، حط VITE_ALLOW_DEMO_BUILD=1.'
      )
    }
  }

  // لو الإعدادات جت من متغيرات البناء بس (public/config.json فاضي)، لازم تتكتب في
  // dist/config.json، وإلا الموقع المرفوع بيفتح من غير رابط ولا مفتاح.
  const runtimeConfig = (env: Record<string, string>): Plugin => ({
    name: 'egsoft-runtime-config',
    closeBundle() {
      const out = path.join(process.cwd(), 'dist', 'config.json')
      let current: Record<string, unknown> = {}
      try {
        current = JSON.parse(fs.readFileSync(out, 'utf8')) as Record<string, unknown>
      } catch {
        current = {}
      }
      const pick = (fileValue: unknown, envValue: string | undefined): string =>
        String(fileValue ?? '').trim() || String(envValue ?? '').trim()
      const merged = {
        supabaseUrl: pick(current.supabaseUrl, env.VITE_SUPABASE_URL),
        supabasePublishableKey: pick(current.supabasePublishableKey, env.VITE_SUPABASE_PUBLISHABLE_KEY),
        turnstileSiteKey: pick(current.turnstileSiteKey, env.VITE_TURNSTILE_SITE_KEY)
      }
      fs.mkdirSync(path.dirname(out), { recursive: true })
      fs.writeFileSync(out, JSON.stringify(merged, null, 2) + '\n')
    }
  })

  // base '/' مش './': المسارات بقت حقيقية (/order/xxx)، ولو الأصول نسبية
  // المتصفح بيطلبها من /order/assets/... والاستضافة بترجّع صفحة HTML بدل الملف.
  return { plugins: [react(), runtimeConfig(loadEnv(mode, process.cwd(), 'VITE_'))], base: '/' }
})
