import { useState, type ReactNode } from 'react'
import { isSupabaseConfigured, supabase } from '../lib/supabase'
import { dataSource } from '../data'
import { hasSession, saveSession } from '../lib/session'
import { loginOwner, signInForAdmin, type BranchRow } from '../lib/ownerAuth'
import SiteLogin from './SiteLogin'
import { LinkedCard, LinkScreen, ResetScreen, SignupScreen } from './OwnerAuthScreens'

/**
 * بوابة الموقع: جلسة الموقع (توكن من قاعدة البيانات) هي اللي بتفتح اللوحة.
 * من غير جلسة: دخول، أو حساب جديد، أو استرجاع كلمة السر، أو ربط المطعم بعد
 * التسجيل. البيانات التجريبية بتفتح من غير أي تسجيل دخول.
 */
export default function LoginGate({ children }: { children: ReactNode }) {
  if (dataSource.meta.isDemo) return <>{children}</>
  // جلسة الموقع بتفتح اللوحة على طول. التوكن بيتأكد منه السيرفر مع أول قراءة؛
  // لو انتهى، المصدر بيرجّعنا هنا.
  if (hasSession()) return <>{children}</>
  if (!isSupabaseConfigured) {
    return (
      <div className="login-wrap">
        <div className="login-card">
          <h1>الموقع مش متوصّل بقاعدة بيانات</h1>
          <p className="muted">
            حط رابط المشروع ومفتاحه المنشور في ملف <code>config.json</code> اللي جنب <code>index.html</code>
            {' '}(<code>supabaseUrl</code> و <code>supabasePublishableKey</code>) وارفع الموقع تاني — مش محتاج build جديد.
            أو اضبط <code>VITE_SUPABASE_URL</code> و <code>VITE_SUPABASE_PUBLISHABLE_KEY</code> وقت البناء.
          </p>
        </div>
      </div>
    )
  }
  return <AuthFlow />
}

type Step = 'login' | 'signup' | 'link' | 'linked' | 'reset'

interface NewAccount {
  username: string
  password: string
  email: string
}

function AuthFlow() {
  const [step, setStep] = useState<Step>('login')
  const [note, setNote] = useState('')
  const [prefill, setPrefill] = useState('')
  const [account, setAccount] = useState<NewAccount | null>(null)
  const [shop, setShop] = useState<{ name: string; code: string; branches: BranchRow[] } | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  // بعد الربط: بندخله على طول بالاسم وكلمة السر اللي كتبهم، بدل ما يعيدهم.
  const openDashboard = async () => {
    if (!account) return
    setBusy(true)
    setError('')
    const result = await loginOwner(account.username, account.password)
    if (!result.ok || !result.token) {
      setBusy(false)
      await supabase?.auth.signOut()
      setNote('الحساب اتعمل. ادخل باسم المستخدم وكلمة السر اللي اخترتهم.')
      setPrefill(account.username)
      setStep('login')
      return
    }
    saveSession({
      token: result.token,
      kind: 'owner',
      label: result.username || account.username,
      branches: Number(result.branches ?? 0),
      expiresAt: String(result.expires_at ?? ''),
      shopCode: result.shop_code ?? undefined,
      shopName: result.shop_name ?? undefined,
      email: result.email ?? account.email
    })
    if (result.email) await signInForAdmin(result.email, account.password)
    window.location.reload()
  }

  const skipLinking = async () => {
    await supabase?.auth.signOut()
    setAccount(null)
    setNote('تمام. أول ما تفتح جهاز الفرع وتشوف كود المطعم، ادخل بيه من «المزيد» وهتظهر كل فروعه.')
    setStep('login')
  }

  if (step === 'signup') {
    return (
      <SignupScreen
        onRegistered={(created) => {
          setAccount(created)
          setStep('link')
        }}
        onBack={() => {
          setStep('login')
          setNote('')
        }}
      />
    )
  }

  if (step === 'link') {
    return (
      <LinkScreen
        onLinked={(linked) => {
          setShop(linked)
          setStep('linked')
        }}
        onSkip={() => void skipLinking()}
      />
    )
  }

  if (step === 'linked' && shop) {
    return (
      <LinkedCard
        shop={shop}
        onOpen={() => void openDashboard()}
        onBack={() => {
          setStep('link')
          setError('')
        }}
      />
    )
  }

  if (step === 'reset') {
    return (
      <ResetScreen
        onDone={(message) => {
          setAccount(null)
          setNote(message)
          setStep('login')
        }}
        onBack={() => setStep('login')}
      />
    )
  }

  return (
    <>
      {error ? (
        <div className="login-wrap">
          <div className="login-card">
            <div className="notice warn">{error}</div>
            <button className="primary-btn" type="button" onClick={() => setError('')}>
              رجوع
            </button>
          </div>
        </div>
      ) : null}
      <SiteLogin
        note={note}
        prefill={prefill}
        onSignup={() => {
          setNote('')
          setStep('signup')
        }}
        onForgot={() => {
          setNote('')
          setStep('reset')
        }}
      />
      {busy ? <div className="login-wrap muted small">بنفتح لوحتك…</div> : null}
    </>
  )
}
