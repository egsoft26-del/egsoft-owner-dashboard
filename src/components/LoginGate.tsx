import { useEffect, useState, type FormEvent, type ReactNode } from 'react'
import type { Session } from '@supabase/supabase-js'
import { isSupabaseConfigured, supabase } from '../lib/supabase'
import { dataSource } from '../data'

/**
 * بوابة الدخول بتتفتح بس لما يكون في قاعدة بيانات حقيقية.
 * البيانات التجريبية بتفتح من غير تسجيل دخول.
 */
export default function LoginGate({ children }: { children: ReactNode }) {
  if (dataSource.meta.isDemo) return <>{children}</>
  return <OwnerGate>{children}</OwnerGate>
}

function OwnerGate({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null>(null)
  const [authLoading, setAuthLoading] = useState(true)
  const [isOwner, setIsOwner] = useState(false)
  const [profileLoading, setProfileLoading] = useState(false)
  const [users, setUsers] = useState<{ username: string; display_name: string }[]>([])
  const [username, setUsername] = useState('')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  useEffect(() => {
    if (!supabase) {
      setAuthLoading(false)
      return
    }
    void supabase.auth.getSession().then(({ data }) => {
      setSession(data.session)
      setAuthLoading(false)
    })
    const { data } = supabase.auth.onAuthStateChange((_event, next) => {
      setSession(next)
      setAuthLoading(false)
      if (!next) setIsOwner(false)
    })
    return () => data.subscription.unsubscribe()
  }, [])

  useEffect(() => {
    if (!supabase || !session) {
      setIsOwner(false)
      return
    }
    let alive = true
    setProfileLoading(true)
    void supabase
      .from('app_users')
      .select('is_owner,is_active')
      .eq('id', session.user.id)
      .maybeSingle()
      .then(({ data: profile, error: profileError }) => {
        if (!alive) return
        if (profileError || !profile?.is_active || !profile?.is_owner) {
          setError(profileError ? 'تعذر التحقق من الحساب.' : 'لوحة المالك متاحة لحساب Owner مفعّل فقط.')
          setIsOwner(false)
          setProfileLoading(false)
          void supabase?.auth.signOut()
          return
        }
        setIsOwner(true)
        setProfileLoading(false)
      })
    return () => {
      alive = false
    }
  }, [session?.user.id])

  useEffect(() => {
    if (session || !supabase) return
    let alive = true
    void supabase.functions
      .invoke('login-users')
      .then(({ data, error: invokeError }) => {
        if (!alive) return
        if (invokeError) {
          setError('تعذر تحميل قائمة المستخدمين من النظام.')
          return
        }
        const list = Array.isArray(data?.users) ? data.users : []
        setUsers(list)
        if (list.length) setUsername(list[0].username)
      })
    return () => {
      alive = false
    }
  }, [session])

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!supabase || !username || !password) return
    setBusy(true)
    setError('')
    const normalized = username.trim().toLowerCase()
    const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(normalized))
    const hash = Array.from(new Uint8Array(digest))
      .map((byte) => byte.toString(16).padStart(2, '0'))
      .join('')
      .slice(0, 40)
    const { error: authError } = await supabase.auth.signInWithPassword({
      email: `u-${hash}@users.egsoft.local`,
      password
    })
    if (authError) {
      setError(authError.message === 'Invalid login credentials' ? 'كلمة المرور غير صحيحة.' : authError.message)
    }
    setBusy(false)
  }

  if (authLoading || profileLoading) {
    return <div className="login-wrap">جارٍ التحقق من صلاحية حساب المالك…</div>
  }
  if (session && isOwner) return <>{children}</>

  return (
    <div className="login-wrap">
      <form className="login-card" onSubmit={submit}>
        <span className="eyebrow">EGSOFT · OWNER</span>
        <h1>لوحة تحكم المالك</h1>
        <p className="muted">تابع فروعك وأيام التشغيل من مكان واحد.</p>
        {!isSupabaseConfigured ? (
          <div className="notice warn">أضف رابط Supabase والمفتاح العام في ملف .env أولاً.</div>
        ) : null}
        <label className="field">
          اسم المستخدم
          <select value={username} onChange={(event) => setUsername(event.target.value)} disabled={!users.length}>
            {users.length ? (
              users.map((user) => (
                <option key={user.username} value={user.username}>
                  {user.display_name}
                </option>
              ))
            ) : (
              <option>جارٍ تحميل الحسابات…</option>
            )}
          </select>
        </label>
        <label className="field">
          كلمة المرور
          <input
            type="password"
            value={password}
            onChange={(event) => setPassword(event.target.value)}
            autoComplete="current-password"
            required
          />
        </label>
        {error ? <div className="notice warn">{error}</div> : null}
        <button className="primary-btn" type="submit" disabled={busy || !username || !password}>
          {busy ? 'جارٍ تسجيل الدخول…' : 'تسجيل الدخول'}
        </button>
        <small className="muted">الدخول متاح لحسابات المالك المفعّلة فقط.</small>
      </form>
    </div>
  )
}
