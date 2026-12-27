import { useCallback, useEffect, useState, type FormEvent, type ReactNode } from 'react'
import type { Session } from '@supabase/supabase-js'
import { isSupabaseConfigured, supabase } from '../lib/supabase'
import { readBranchSession, saveBranchSession } from '../lib/branchSession'
import { dataSource } from '../data'

/**
 * بوابة الدخول بتتفتح بس لما يكون في قاعدة بيانات حقيقية.
 * البيانات التجريبية بتفتح من غير تسجيل دخول.
 */
export default function LoginGate({ children }: { children: ReactNode }) {
  if (dataSource.meta.isDemo) return <>{children}</>
  if (readBranchSession()) return <>{children}</>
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

  const loadShop = useCallback(async () => {
    if (!supabase || !session) return
    setOwner(undefined)
    const [shopResult, branchResult] = await Promise.all([
      supabase.from('shops').select('id').limit(1).maybeSingle(),
      supabase.from('branches').select('id').limit(50)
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
  if (!session) return <AuthForm />
  if (owner === undefined) return <div className="login-wrap">جارٍ تحميل حسابك…</div>
  if (!owner.hasShop && owner.branches === 0) return <Onboarding onDone={loadShop} />
  if (error) return <div className="login-wrap">{error}</div>
  return <>{children}</>
}

function AuthForm() {
  const [mode, setMode] = useState<'in' | 'up' | 'branch' | 'reset'>('in')
  const [fullName, setFullName] = useState('')
  const [mobile, setMobile] = useState('')
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [branchCode, setBranchCode] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [info, setInfo] = useState('')
  const [pendingConfirm, setPendingConfirm] = useState('')

  const submitBranch = async () => {
    if (!supabase) return
    const { data, error: rpcError } = await supabase.rpc('branch_login', {
      p_code: branchCode.trim(),
      p_password: password
    })
    if (rpcError) {
      setError(rpcError.message)
      return
    }
    const result = data as
      | { ok?: boolean; error?: string; token?: string; expires_at?: string; branch?: Record<string, string>; shop?: Record<string, string> }
      | null
    if (!result?.ok || !result.token) {
      setError(result?.error ?? 'كود الفرع أو كلمة السر غلط.')
      return
    }
    saveBranchSession({
      token: result.token,
      expiresAt: String(result.expires_at ?? ''),
      branchId: String(result.branch?.id ?? ''),
      branchName: String(result.branch?.name ?? ''),
      branchCode: String(result.branch?.code ?? branchCode.trim().toUpperCase()),
      currency: String(result.branch?.currency ?? 'EGP'),
      shopName: String(result.shop?.name ?? '')
    })
    window.location.reload()
  }

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!supabase) return
    setBusy(true)
    setError('')
    setInfo('')
    if (mode === 'branch') {
      await submitBranch()
      setBusy(false)
      return
    }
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
    return (
      <div className="login-wrap">
        <div className="login-card">
          <span className="eyebrow">EGSOFT · OWNER</span>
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
        </div>
      </div>
    )
  }

  return (
    <div className="login-wrap">
      <form className="login-card" onSubmit={submit}>
        <span className="eyebrow">EGSOFT · OWNER</span>
        <h1>لوحة تحكم المالك</h1>
        <p className="muted">
          {mode === 'branch'
            ? 'دخول فرع بكوده وكلمة السر. الحساب ده بيشوف بيانات الفرع ده بس.'
            : mode === 'in'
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
        {mode === 'branch' ? (
          <label className="field">
            كود الفرع
            <input
              value={branchCode}
              onChange={(event) => setBranchCode(event.target.value)}
              placeholder="KFS"
              autoComplete="off"
              required
            />
          </label>
        ) : (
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
        )}
        {mode !== 'reset' ? (
          <label className="field">
            كلمة السر
            <input
              type="password"
              value={password}
              onChange={(event) => setPassword(event.target.value)}
              autoComplete={mode === 'in' ? 'current-password' : 'new-password'}
              minLength={mode === 'branch' ? undefined : 8}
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
            (mode === 'branch'
              ? !branchCode || !password
              : mode === 'reset'
                ? !email
                : mode === 'up'
                  ? !email || !password || !fullName || !mobile
                  : !email || !password)
          }
        >
          {busy
            ? 'لحظة…'
            : mode === 'branch'
              ? 'دخول الفرع'
              : mode === 'in'
                ? 'تسجيل الدخول'
                : mode === 'up'
                  ? 'إنشاء الحساب'
                  : 'ابعت لينك الاسترجاع'}
        </button>
        <button
          type="button"
          className="linkbtn"
          onClick={() => {
            setMode(mode === 'branch' ? 'in' : 'branch')
            setError('')
            setInfo('')
          }}
        >
          {mode === 'branch' ? 'دخول المالك بالإيميل' : 'دخول فرع بكود وكلمة سر'}
        </button>
        {mode !== 'branch' && mode !== 'reset' ? (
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
        ) : null}
        {mode === 'reset' ? (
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
        ) : null}
      </form>
    </div>
  )
}

interface OnboardingResult {
  title: string
  shopCode?: string
  ingestKey?: string
  branchCount?: number
}

function Onboarding({ onDone }: { onDone: () => void }) {
  const [mode, setMode] = useState<'branch' | 'shop-code' | 'new-shop'>('branch')
  const [branchCode, setBranchCode] = useState('')
  const [branchPassword, setBranchPassword] = useState('')
  const [shopCodeInput, setShopCodeInput] = useState('')
  const [shopName, setShopName] = useState('')
  const [branchName, setBranchName] = useState('')
  const [currency, setCurrency] = useState('EGP')
  const [timezone, setTimezone] = useState('Africa/Cairo')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [result, setResult] = useState<OnboardingResult | null>(null)

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!supabase) return
    setBusy(true)
    setError('')

    if (mode === 'branch') {
      const { data, error: rpcError } = await supabase.rpc('attach_branch', {
        p_code: branchCode.trim(),
        p_password: branchPassword
      })
      if (rpcError) {
        setError(rpcError.message)
        setBusy(false)
        return
      }
      const attached = data as { ok?: boolean; error?: string; branch?: { name?: string } } | null
      if (!attached?.ok) {
        setError(attached?.error ?? 'كود الفرع أو كلمة السر غلط.')
        setBusy(false)
        return
      }
      setResult({ title: attached.branch?.name ?? branchCode.trim().toUpperCase() })
      setBusy(false)
      return
    }

    if (mode === 'shop-code') {
      const { data, error: rpcError } = await supabase.rpc('claim_shop_by_code', {
        p_code: shopCodeInput.trim()
      })
      if (rpcError) {
        setError(rpcError.message)
        setBusy(false)
        return
      }
      const claimed = data as { shop_name?: string; shop_code?: string; branches?: unknown[] } | null
      setResult({
        title: claimed?.shop_name ?? shopName.trim(),
        shopCode: claimed?.shop_code ?? shopCodeInput.trim().toUpperCase(),
        branchCount: Array.isArray(claimed?.branches) ? claimed.branches.length : 0
      })
      setBusy(false)
      return
    }

    const { data, error: rpcError } = await supabase.rpc('create_shop_with_branch', {
      p_shop_name: shopName.trim(),
      p_branch_name: branchName.trim(),
      p_branch_code: null,
      p_currency: currency,
      p_timezone: timezone
    })
    if (rpcError) {
      setError(rpcError.message)
      setBusy(false)
      return
    }
    const created = data as { shop_name?: string; shop_code?: string; ingest_key?: string } | null
    setResult({
      title: created?.shop_name ?? shopName.trim(),
      shopCode: created?.shop_code ?? '',
      ingestKey: created?.ingest_key ?? undefined,
      branchCount: 1
    })
    setBusy(false)
  }

  if (result) {
    return (
      <div className="login-wrap">
        <div className="login-card">
          <span className="eyebrow">EGSOFT · OWNER</span>
          <h1>«{result.title}» جاهز</h1>
          {result.shopCode ? (
            <div className="field">
              كود المتجر
              <code className="keybox">{result.shopCode}</code>
            </div>
          ) : null}
          {result.ingestKey ? (
            <div className="field">
              مفتاح رفع أول فرع
              <code className="keybox">{result.ingestKey}</code>
            </div>
          ) : null}
          {result.branchCount !== undefined && !result.ingestKey ? (
            <div className="notice info">
              {result.branchCount
                ? `الفروع المربوطة بحسابك: ${result.branchCount}.`
                : 'مفيش فروع مربوطة لسه. ضيف فرع بكوده وكلمة السر بتاعته من اللوحة.'}
            </div>
          ) : null}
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
        <h1>اربط فرعك</h1>
        <p className="muted">
          {mode === 'branch'
            ? 'اكتب كود الفرع وكلمة السر اللي بيظهرهم تطبيق الفرع. الفرع ده هو اللي هتشوفه في اللوحة.'
            : mode === 'shop-code'
              ? 'لو معاك كود متجر من اللي باعلك البرنامج، اكتبه هنا.'
              : 'لو مش عندك فرع مسجل لسه، اعمل متجر وأول فرع من هنا.'}
        </p>

        {mode === 'branch' ? (
          <>
            <label className="field">
              كود الفرع
              <input
                value={branchCode}
                onChange={(event) => setBranchCode(event.target.value)}
                placeholder="TST184"
                autoComplete="off"
              />
            </label>
            <label className="field">
              كلمة سر الفرع
              <input
                type="password"
                value={branchPassword}
                onChange={(event) => setBranchPassword(event.target.value)}
                autoComplete="off"
              />
            </label>
          </>
        ) : null}

        {mode === 'shop-code' ? (
          <label className="field">
            كود المتجر
            <input
              value={shopCodeInput}
              onChange={(event) => setShopCodeInput(event.target.value)}
              placeholder="A3F9C21B7D"
              autoComplete="off"
            />
          </label>
        ) : null}

        {mode === 'new-shop' ? (
          <>
            <label className="field">
              اسم المتجر
              <input value={shopName} onChange={(event) => setShopName(event.target.value)} />
            </label>
            <label className="field">
              اسم أول فرع
              <input value={branchName} onChange={(event) => setBranchName(event.target.value)} />
            </label>
            <label className="field">
              عملة الفرع
              <select value={currency} onChange={(event) => setCurrency(event.target.value)}>
                <option value="EGP">جنيه مصري (ج.م)</option>
                <option value="SAR">ريال سعودي (ر.س)</option>
              </select>
            </label>
            <label className="field">
              توقيت الفرع
              <select value={timezone} onChange={(event) => setTimezone(event.target.value)}>
                <option value="Africa/Cairo">Africa/Cairo</option>
                <option value="Asia/Riyadh">Asia/Riyadh</option>
              </select>
            </label>
          </>
        ) : null}

        {error ? <div className="notice warn">{error}</div> : null}

        <button
          className="primary-btn"
          type="submit"
          disabled={
            busy ||
            (mode === 'branch'
              ? !branchCode || !branchPassword
              : mode === 'shop-code'
                ? !shopCodeInput
                : !shopName || !branchName)
          }
        >
          {busy ? 'لحظة…' : mode === 'branch' ? 'ربط الفرع' : mode === 'shop-code' ? 'اربط المتجر' : 'إنشاء المتجر'}
        </button>

        <button
          type="button"
          className="linkbtn"
          onClick={() => {
            setMode(mode === 'new-shop' ? 'branch' : 'new-shop')
            setError('')
          }}
        >
          {mode === 'new-shop' ? 'عندي كود فرع' : 'معنديش كود فرع'}
        </button>
        <button
          type="button"
          className="linkbtn"
          onClick={() => {
            setMode(mode === 'shop-code' ? 'branch' : 'shop-code')
            setError('')
          }}
        >
          {mode === 'shop-code' ? 'رجوع لكود الفرع' : 'عندي كود متجر'}
        </button>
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
