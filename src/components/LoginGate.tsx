import { useCallback, useEffect, useState, type FormEvent, type ReactNode } from 'react'
import type { Session } from '@supabase/supabase-js'
import { isSupabaseConfigured, supabase } from '../lib/supabase'
import { dataSource } from '../data'

/**
 * بوابة الدخول بتتفتح بس لما يكون في قاعدة بيانات حقيقية.
 * البيانات التجريبية بتفتح من غير تسجيل دخول.
 */
export default function LoginGate({ children }: { children: ReactNode }) {
  if (dataSource.meta.isDemo) return <>{children}</>
  return <SupabaseGate>{children}</SupabaseGate>
}

type ShopState = undefined | null | { id: string; name: string }

function SupabaseGate({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null>(null)
  const [checking, setChecking] = useState(true)
  const [shop, setShop] = useState<ShopState>(undefined)
  const [error, setError] = useState('')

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
      setSession(next)
      setChecking(false)
      if (!next) setShop(undefined)
    })
    return () => data.subscription.unsubscribe()
  }, [])

  const loadShop = useCallback(async () => {
    if (!supabase || !session) return
    setShop(undefined)
    const { data, error: shopError } = await supabase.from('shops').select('id,name').limit(1).maybeSingle()
    if (shopError) {
      setError(shopError.message)
      setShop(null)
      return
    }
    setShop(data ? { id: String(data.id), name: String(data.name) } : null)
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
  if (!session) return <AuthForm />
  if (shop === undefined) return <div className="login-wrap">جارٍ تحميل المتجر…</div>
  if (shop === null) return <Onboarding onDone={loadShop} />
  if (error) return <div className="login-wrap">{error}</div>
  return <>{children}</>
}

function AuthForm() {
  const [mode, setMode] = useState<'in' | 'up'>('in')
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [info, setInfo] = useState('')

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!supabase) return
    setBusy(true)
    setError('')
    setInfo('')
    if (mode === 'in') {
      const { error: authError } = await supabase.auth.signInWithPassword({
        email: email.trim(),
        password
      })
      if (authError) {
        setError(
          authError.message === 'Invalid login credentials'
            ? 'الإيميل أو كلمة السر غلط.'
            : authError.message
        )
      }
    } else {
      const { data, error: authError } = await supabase.auth.signUp({ email: email.trim(), password })
      if (authError) setError(authError.message)
      else if (!data.session) setInfo('بعتنا لينك تأكيد على الإيميل. افتحه، وبعدها سجّل دخول من هنا.')
      else setInfo('الحساب اتعمل.')
    }
    setBusy(false)
  }

  return (
    <div className="login-wrap">
      <form className="login-card" onSubmit={submit}>
        <span className="eyebrow">EGSOFT · OWNER</span>
        <h1>لوحة تحكم المالك</h1>
        <p className="muted">
          {mode === 'in' ? 'سجّل دخول بحساب المالك.' : 'اعمل حساب المالك على نفس الإيميل اللي هتستخدمه.'}
        </p>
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
        {error ? <div className="notice warn">{error}</div> : null}
        {info ? <div className="notice info">{info}</div> : null}
        <button className="primary-btn" type="submit" disabled={busy || !email || !password}>
          {busy ? 'لحظة…' : mode === 'in' ? 'تسجيل الدخول' : 'إنشاء الحساب'}
        </button>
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
      </form>
    </div>
  )
}

function Onboarding({ onDone }: { onDone: () => void }) {
  const [shopName, setShopName] = useState('')
  const [branchName, setBranchName] = useState('')
  const [currency, setCurrency] = useState('EGP')
  const [timezone, setTimezone] = useState('Africa/Cairo')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [ingestKey, setIngestKey] = useState<string | null>(null)

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!supabase) return
    setBusy(true)
    setError('')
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
    const result = data as { ingest_key?: string } | null
    setIngestKey(result?.ingest_key ?? null)
    setBusy(false)
  }

  if (ingestKey) {
    return (
      <div className="login-wrap">
        <div className="login-card">
          <span className="eyebrow">EGSOFT · OWNER</span>
          <h1>المتجر جاهز</h1>
          <p className="muted">
            دي كلمة سر رفع البيانات بتاعة أول فرع. حطها في إعدادات تطبيق الفرع عشان يبدأ يرفع ملخص كل ساعة.
          </p>
          <code className="keybox">{ingestKey}</code>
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
        <h1>خطوة واحدة قبل ما تبدأ</h1>
        <p className="muted">اسم المتجر واسم أول فرع، وبعدها تقدر تضيف فروع تانية من جوه اللوحة.</p>
        <label className="field">
          اسم المتجر
          <input value={shopName} onChange={(event) => setShopName(event.target.value)} required />
        </label>
        <label className="field">
          اسم أول فرع
          <input value={branchName} onChange={(event) => setBranchName(event.target.value)} required />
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
        {error ? <div className="notice warn">{error}</div> : null}
        <button className="primary-btn" type="submit" disabled={busy || !shopName || !branchName}>
          {busy ? 'لحظة…' : 'إنشاء المتجر'}
        </button>
      </form>
    </div>
  )
}
