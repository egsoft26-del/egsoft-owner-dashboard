import { useCallback, useEffect, useState, type FormEvent, type ReactNode } from 'react'
import type { Session } from '@supabase/supabase-js'
import { isSupabaseConfigured, supabase } from '../lib/supabase'
import { dataSource } from '../data'
import SiteLogin from './SiteLogin'
import { hasSession } from '../lib/session'

/**
 * بوابة الدخول بتتفتح بس لما يكون في قاعدة بيانات حقيقية.
 * البيانات التجريبية بتفتح من غير تسجيل دخول.
 *
 * المسار واحد: حساب بإيميل وكلمة سر، وبعدها كود المتجر مرة واحدة.
 * مفيش كلمة سر لكل فرع.
 */
export default function LoginGate({ children }: { children: ReactNode }) {
  if (dataSource.meta.isDemo) return <>{children}</>
  // جلسة الموقع (اسم مستخدم أو كود فرع) بتفتح اللوحة على طول.
  // التوكن بيتأكد منه السيرفر مع أول قراءة؛ لو انتهى، المصدر بيرجّعنا هنا.
  if (hasSession()) return <>{children}</>
  return <SupabaseGate>{children}</SupabaseGate>
}

interface OwnerState {
  hasShop: boolean
  branches: number
}

const PENDING_PROFILE_KEY = 'egsoft.pending.profile'

// رسايل الأخطاء الجاية من Supabase بالإنجليزي بتتحول لعربي واضح
function plainAuthError(message: string): string {
  if (/already registered|already exists|user already/i.test(message)) {
    return 'الإيميل ده معمول بيه حساب قبل كده. سجّل دخول، أو استرجع كلمة السر.'
  }
  if (/rate limit|too many/i.test(message)) {
    return 'محاولات كتير في وقت قصير. استنى شوية وجرّب تاني.'
  }
  if (/email/i.test(message) && /invalid/i.test(message)) {
    return 'الإيميل ده مش مقبول. اكتب إيميل حقيقي.'
  }
  if (/not confirmed/i.test(message)) {
    return 'الإيميل لسه مش متأكد. افتح لينك التأكيد اللي في إيميلك الأول، وبعدها سجّل دخول.'
  }
  return message
}

function isRecoveryLink(): boolean {
  return new URLSearchParams(window.location.search).get('mode') === 'recovery'
}

function SupabaseGate({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null>(null)
  const [checking, setChecking] = useState(true)
  const [owner, setOwner] = useState<OwnerState | undefined>(undefined)
  const [error, setError] = useState('')

  // الاسم والموبايل اللي اتكتبوا وقت التسجيل بيتحفظوا أول ما الجلسة تبقى موجودة
  useEffect(() => {
    if (!supabase || !session) return
    const raw = window.localStorage.getItem(PENDING_PROFILE_KEY)
    if (!raw) return
    try {
      const pending = JSON.parse(raw) as { full_name?: string; mobile?: string }
      void supabase
        .from('owner_profiles')
        .upsert(
          {
            user_id: session.user.id,
            full_name: pending.full_name ?? '',
            mobile: pending.mobile ?? ''
          },
          { onConflict: 'user_id' }
        )
        .then(() => window.localStorage.removeItem(PENDING_PROFILE_KEY))
    } catch {
      window.localStorage.removeItem(PENDING_PROFILE_KEY)
    }
  }, [session])

  useEffect(() => {
    if (!supabase) {
      setChecking(false)
      return
    }
    void supabase.auth.getSession().then(({ data }) => {
      setSession(data.session)
      setChecking(false)
    })
    const { data } = supabase.auth.onAuthStateChange((_event, next) => {
      // نفس المستخدم (تحديث توكن أو تغيير كلمة سر) ما يعملش remount للوحة،
      // عشان رسايل التأكيد اللي على الشاشة ما تختفيش.
      setSession((prev) => (prev && next && prev.user.id === next.user.id ? prev : next))
      setChecking(false)
      if (!next) setOwner(undefined)
    })
    return () => data.subscription.unsubscribe()
  }, [])

  // الحساب بيملك متجر واحد بس: المتجر اللي كوده اتكتب هنا.
  // الفروع بتظهر كلها لوحدها من غير ما حد يضيفها بكود أو كلمة سر.
  const loadShop = useCallback(async () => {
    if (!supabase || !session) return
    setOwner(undefined)
    setError('')
    const [shopResult, branchResult] = await Promise.all([
      supabase.from('shops').select('id').limit(1).maybeSingle(),
      supabase.from('branches').select('id').limit(200)
    ])
    if (shopResult.error) setError(shopResult.error.message)
    setOwner({
      hasShop: Boolean(shopResult.data),
      branches: branchResult.data?.length ?? 0
    })
  }, [session])

  useEffect(() => {
    void loadShop()
  }, [loadShop])

  if (!isSupabaseConfigured) {
    return (
      <div className="login-wrap">
        <div className="login-card">
          <h1>الإعدادات ناقصة</h1>
          <p className="muted">ضيف VITE_SUPABASE_URL و VITE_SUPABASE_PUBLISHABLE_KEY في ملف .env وبعدها اعمل build.</p>
        </div>
      </div>
    )
  }
  if (checking) return <div className="login-wrap">جارٍ التحقق من الجلسة…</div>
  if (isRecoveryLink() && session) return <SetNewPassword />
  if (!session) return <SiteLogin emailForm={<AuthForm bare />} />
  if (owner === undefined) return <div className="login-wrap">جارٍ تحميل حسابك…</div>
  if (!owner.hasShop) return <Onboarding onDone={loadShop} />
  if (error) return <div className="login-wrap">{error}</div>
  return <>{children}</>
}

function AuthForm({ bare = false }: { bare?: boolean }) {
  const [mode, setMode] = useState<'in' | 'up' | 'reset'>('in')
  const [fullName, setFullName] = useState('')
  const [mobile, setMobile] = useState('')
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [info, setInfo] = useState('')
  const [pendingConfirm, setPendingConfirm] = useState('')

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!supabase) return
    setBusy(true)
    setError('')
    setInfo('')
    if (mode === 'reset') {
      const { error: resetError } = await supabase.auth.resetPasswordForEmail(email.trim(), {
        redirectTo: `${window.location.origin}${window.location.pathname}?mode=recovery`
      })
      if (resetError) setError(resetError.message)
      else setInfo('بعتنالك لينك على الإيميل تغيّر منه كلمة السر. لو مش لاقيه، بص في السبام.')
      setBusy(false)
      return
    }
    if (mode === 'in') {
      const { error: authError } = await supabase.auth.signInWithPassword({
        email: email.trim(),
        password
      })
      if (authError) {
        setError(
          authError.message === 'Invalid login credentials'
            ? 'الإيميل أو كلمة السر غلط.'
            : plainAuthError(authError.message)
        )
      }
    } else {
      window.localStorage.setItem(
        PENDING_PROFILE_KEY,
        JSON.stringify({ full_name: fullName.trim(), mobile: mobile.trim() })
      )
      const { data, error: authError } = await supabase.auth.signUp({ email: email.trim(), password })
      if (authError) setError(plainAuthError(authError.message))
      else if (!data.session) setPendingConfirm(email.trim())
      else setInfo('الحساب اتعمل.')
    }
    setBusy(false)
  }

  if (pendingConfirm) {
    const body = (
      <>
        <h1>الحساب مستني تأكيد الإيميل</h1>
        <p className="muted">
          الحساب اتعمل على <b dir="ltr">{pendingConfirm}</b>، بس لسه مش مفعّل. مش هتقدر تسجّل دخول قبل ما تفتح لينك
          التأكيد اللي اتبعت على الإيميل ده.
        </p>
        <div className="notice warn">
          لو اللينك مش في الوارد، بص في السبام. من غير تأكيد الإيميل الحساب مش هيفتح.
        </div>
        <button
          className="primary-btn"
          type="button"
          onClick={() => {
            setPendingConfirm('')
            setMode('in')
          }}
        >
          فعّلت الإيميل — سجّل دخول
        </button>
      </>
    )
    if (bare) return <div className="loginform">{body}</div>
    return (
      <div className="login-wrap">
        <div className="login-card">
          <span className="eyebrow">EGSOFT · OWNER</span>
          {body}
        </div>
      </div>
    )
  }

  const fields = (
    <>
      <p className="muted">
        {mode === 'in'
          ? 'سجّل دخول بحساب المالك.'
          : mode === 'up'
            ? 'اعمل حساب المالك على نفس الإيميل اللي هتستخدمه.'
            : 'اكتب إيميلك وهنبعتلك لينك تغيّر منه كلمة السر.'}
      </p>
      {mode === 'up' ? (
        <>
          <label className="field">
            الاسم
            <input value={fullName} onChange={(event) => setFullName(event.target.value)} required />
          </label>
          <label className="field">
            الموبايل
            <input
              value={mobile}
              onChange={(event) => setMobile(event.target.value)}
              inputMode="tel"
              placeholder="01xxxxxxxxx"
              required
            />
          </label>
        </>
      ) : null}
      <label className="field">
        الإيميل
        <input
          type="email"
          value={email}
          onChange={(event) => setEmail(event.target.value)}
          autoComplete="email"
          required
        />
      </label>
      {mode !== 'reset' ? (
        <label className="field">
          كلمة السر
          <input
            type="password"
            value={password}
            onChange={(event) => setPassword(event.target.value)}
            autoComplete={mode === 'in' ? 'current-password' : 'new-password'}
            minLength={8}
            required
          />
        </label>
      ) : null}
      {error ? <div className="notice warn">{error}</div> : null}
      {info ? <div className="notice info">{info}</div> : null}
      <button
        className="primary-btn"
        type="submit"
        disabled={
          busy ||
          (mode === 'reset' ? !email : mode === 'up' ? !email || !password || !fullName || !mobile : !email || !password)
        }
      >
        {busy
          ? 'لحظة…'
          : mode === 'in'
            ? 'تسجيل الدخول'
            : mode === 'up'
              ? 'إنشاء الحساب'
              : 'ابعت لينك الاسترجاع'}
      </button>
      {mode !== 'reset' ? (
        <>
          <button
            type="button"
            className="linkbtn"
            onClick={() => {
              setMode(mode === 'in' ? 'up' : 'in')
              setError('')
              setInfo('')
            }}
          >
            {mode === 'in' ? 'مفيش حساب؟ اعمل حساب جديد' : 'عندك حساب؟ سجّل دخول'}
          </button>
          {mode === 'in' ? (
            <button
              type="button"
              className="linkbtn"
              onClick={() => {
                setMode('reset')
                setError('')
                setInfo('')
              }}
            >
              نسيت كلمة السر؟
            </button>
          ) : null}
        </>
      ) : (
        <button
          type="button"
          className="linkbtn"
          onClick={() => {
            setMode('in')
            setError('')
            setInfo('')
          }}
        >
          رجوع لتسجيل الدخول
        </button>
      )}
    </>
  )

  if (bare) return <form className="loginform" onSubmit={submit}>{fields}</form>

  return (
    <div className="login-wrap">
      <form className="login-card" onSubmit={submit}>
        <span className="eyebrow">EGSOFT · OWNER</span>
        <h1>لوحة تحكم المالك</h1>
        {fields}
      </form>
    </div>
  )
}

interface OnboardingResult {
  shopName: string
  shopCode: string
  branchCount: number
}

function Onboarding({ onDone }: { onDone: () => void }) {
  const [shopCodeInput, setShopCodeInput] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [result, setResult] = useState<OnboardingResult | null>(null)

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!supabase) return
    setBusy(true)
    setError('')
    const { data, error: rpcError } = await supabase.rpc('claim_shop_by_code', {
      p_code: shopCodeInput.trim()
    })
    if (rpcError) {
      setError(rpcError.message)
      setBusy(false)
      return
    }
    const claimed = data as
      | { ok?: boolean; shop_name?: string; shop_code?: string; branches?: unknown[] }
      | null
    setResult({
      shopName: claimed?.shop_name ?? '',
      shopCode: claimed?.shop_code ?? shopCodeInput.trim().toUpperCase(),
      branchCount: Array.isArray(claimed?.branches) ? claimed.branches.length : 0
    })
    setBusy(false)
  }

  if (result) {
    return (
      <div className="login-wrap">
        <div className="login-card">
          <span className="eyebrow">EGSOFT · OWNER</span>
          <h1>«{result.shopName || 'متجرك'}» بقى على حسابك</h1>
          <div className="field">
            كود المتجر
            <code className="keybox">{result.shopCode}</code>
          </div>
          <div className="notice info">
            {result.branchCount
              ? `الفروع اللي على المتجر: ${result.branchCount}. كلها هتظهر في اللوحة.`
              : 'لسه مفيش فرع رفع بياناته. أول ما جهاز فرع يشتغل بكود المتجر ده هيظهر هنا لوحده.'}
          </div>
          <button className="primary-btn" type="button" onClick={onDone}>
            افتح اللوحة
          </button>
        </div>
      </div>
    )
  }

  return (
    <div className="login-wrap">
      <form className="login-card" onSubmit={submit}>
        <span className="eyebrow">EGSOFT · OWNER</span>
        <h1>اربط متجرك</h1>
        <p className="muted">
          اكتب كود المتجر مرة واحدة. الكود بيظهر في شاشة الإدارة في جهاز الكاشير الرئيسي، وبعدها كل فروع المتجر
          بتظهر في اللوحة على طول.
        </p>
        <label className="field">
          كود المتجر
          <input
            value={shopCodeInput}
            onChange={(event) => setShopCodeInput(event.target.value)}
            placeholder="A3F9C21B7D"
            autoComplete="off"
          />
        </label>
        {error ? <div className="notice warn">{error}</div> : null}
        <button className="primary-btn" type="submit" disabled={busy || !shopCodeInput.trim()}>
          {busy ? 'لحظة…' : 'اربط المتجر'}
        </button>
        <p className="muted small">
          لو الكود مش معاك، افتح تطبيق الكاشير على الجهاز الرئيسي، وروح لإعدادات المتجر، وهتلاقي الكود مكتوب هناك.
        </p>
        <button
          type="button"
          className="linkbtn"
          onClick={() => {
            void supabase?.auth.signOut()
          }}
        >
          تسجيل الخروج من الحساب
        </button>
      </form>
    </div>
  )
}

function SetNewPassword() {
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!supabase) return
    setBusy(true)
    setError('')
    const { error: updateError } = await supabase.auth.updateUser({ password })
    if (updateError) {
      setError(updateError.message)
      setBusy(false)
      return
    }
    window.location.replace(`${window.location.origin}${window.location.pathname}`)
  }

  return (
    <div className="login-wrap">
      <form className="login-card" onSubmit={submit}>
        <span className="eyebrow">EGSOFT · OWNER</span>
        <h1>كلمة سر جديدة</h1>
        <p className="muted">اكتب كلمة السر الجديدة، وهتدخل بيها من المرة الجاية.</p>
        <label className="field">
          كلمة السر الجديدة
          <input
            type="password"
            value={password}
            onChange={(event) => setPassword(event.target.value)}
            autoComplete="new-password"
            minLength={8}
            required
          />
        </label>
        {error ? <div className="notice warn">{error}</div> : null}
        <button className="primary-btn" type="submit" disabled={busy || password.length < 8}>
          {busy ? 'لحظة…' : 'حفظ كلمة السر'}
        </button>
      </form>
    </div>
  )
}
