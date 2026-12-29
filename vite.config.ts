import { defineConfig, loadEnv } from 'vite'
import react from '@vitejs/plugin-react'

// بناء الإنتاج لازم يكون متوصّل بقاعدة البيانات. من غير المتغيرين دول الموقع بيفتح
// على بيانات تجريبية بدل بيانات فروع المالك، وده حصل فعلًا مرة ووصل للإنتاج.
const REQUIRED = ['VITE_SUPABASE_URL', 'VITE_SUPABASE_PUBLISHABLE_KEY']

export default defineConfig(({ command, mode }) => {
  if (command === 'build') {
    const env = loadEnv(mode, process.cwd(), 'VITE_')
    const allowDemo = env.VITE_ALLOW_DEMO_BUILD === '1'
    const missing = REQUIRED.filter((key) => !env[key])
    if (missing.length && !allowDemo) {
      throw new Error(
        `بناء الإنتاج محتاج ${missing.join(' و ')} في ملف .env جوّه مجلد المشروع. ` +
          'من غيرهم الموقع بيفتح على بيانات تجريبية، مش بيانات فروع المالك. ' +
          'لو البناء التجريبي مطلوب بالسؤال ده، حط VITE_ALLOW_DEMO_BUILD=1.'
      )
    }
  }

  // base '/' مش './': العناوين النضيفة (/owner، /table/<code>) بتفتح index.html من
  // مسار أعمق، و'./' كان بيخلي الأصول تتحسب من المسار ده فالصفحة تفتح فاضية.
  return { plugins: [react()], base: '/' }
})
