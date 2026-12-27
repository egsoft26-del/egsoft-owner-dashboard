import { useState, type FormEvent, type ReactNode } from 'react'
import { supabase } from '../lib/supabase'
import { saveSession } from '../lib/session'

/**
 * الدخول على الموقع تلات طرق:
 *   1) اسم المستخدم + كلمة السر: بيفتح كل الفروع المسجلة بنفس الاسم.
 *   2) كود الفرع + كلمة السر: بيفتح الفرع ده لوحده (للفرع اللي ما كتبش اسم مستخدم).
 *   3) الإيميل: حساب Supabase القديم بكود المتجر، زي ما هو.
 *
 * الأول والتاني بيرجعوا توكن من قاعدة البيانات (dashboard_login_owner /
 * dashboard_login_branch)، والتالت بيتحقق منه Supabase Auth نفسه.
 */

type Tab = 'user' | 'code' | 'email'

interface LoginResponse {
  ok?: boolean
  error?: string
  token?: string
  expires_at?: string
  username?: string | null
  branches?: number
  branch?: { name?: string }
}

function rpcErrorText(message: string): string {
  if (/Could not find the function|does not exist|schema cache/i.test(message)) {
    return 'الدخول ده لسه مش متظبط على السيرفر. شغّل ملف egsoft-dashboard-owner-login.sql في قاعدة البيانات الأول.'
  }
  if (/rate limit|too many/i.test(message)) return 'محاولات كتير في وقت قصير. استنى شوية وجرّب تاني.'
  return message
}

export default function SiteLogin({ emailForm }: { emailForm: ReactNode }) {
  const [tab, setTab] = useState<Tab>('user')

  return (
    <div className="login-wrap">
      <div className="login-card">
        <span className="eyebrow">EGSOFT · OWNER</span>
        <h1>لوحة تحكم المالك</h1>
        <div className="logintabs" role="tablist" aria-label="طريقة الدخول">
          <button
            type="button"
            role="tab"
            aria-selected={tab === 'user'}
            className={`logintab ${tab === 'user' ? 'on' : ''}`}
            onClick={() => setTab('user')}
          >
            اسم المستخدم
          </button>
          <button
            type="button"
            role="tab"
            aria-selected={tab === 'code'}
            className={`logintab ${tab === 'code' ? 'on' : ''}`}
            onClick={() => setTab('code')}
          >
            كود الفرع
          </button>
          <button
            type="button"
            role="tab"
            aria-selected={tab === 'email'}
            className={`logintab ${tab === 'email' ? 'on' : ''}`}
            onClick={() => setTab('email')}
          >
            الإيميل
          </button>
        </div>
        {tab === 'user' ? <UsernameForm /> : null}
        {tab === 'code' ? <BranchCodeForm /> : null}
        {tab === 'email' ? emailForm : null}
      </div>
    </div>
  )
}

function useLogin() {
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  const run = async (
    rpc: 'dashboard_login_owner' | 'dashboard_login_branch',
    args: Record<string, unknown>,
    label: (result: LoginResponse) => string
  ) => {
    if (!supabase) {
      setError('إعدادات Supabase ناقصة على الموقع.')
      return
    }
    setBusy(true)
    setError('')
    const { data, error: rpcError } = await supabase.rpc(rpc, args)
    if (rpcError) {
      setError(rpcErrorText(rpcError.message))
      setBusy(false)
      return
    }
    const result = (data ?? {}) as LoginResponse
    if (!result.ok || !result.token) {
      setError(result.error || 'مقدرناش ندخّلك. راجع الاسم وكلمة السر.')
      setBusy(false)
      return
    }
    saveSession({
      token: result.token,
      kind: rpc === 'dashboard_login_owner' ? 'owner' : 'branch',
      label: label(result),
      branches: Number(result.branches ?? 1),
      expiresAt: String(result.expires_at ?? '')
    })
    // المصدر بيتحدد وقت تحميل الصفحة، فبنعيد التحميل عشان اللوحة تفتح على الجلسة الجديدة
    window.location.reload()
  }

  return { busy, error, setError, run }
}

function UsernameForm() {
  const [username, setUsername] = useState('')
  const [password, setPassword] = useState('')
  const { busy, error, run } = useLogin()

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    await run(
      'dashboard_login_owner',
      { p_username: username.trim(), p_password: password },
      (result) => result.username || username.trim()
    )
  }

  return (
    <form className="loginform" onSubmit={submit}>
      <p className="muted">
        اسم المستخدم اللي اتكتب في إعدادات جهاز الفرع، في «حساب المالك على الموقع». بيفتح كل الفروع المسجلة بنفس
        الاسم مع بعض.
      </p>
      <label className="field">
        اسم المستخدم
        <input
          value={username}
          onChange={(event) => setUsername(event.target.value)}
          autoComplete="username"
          dir="ltr"
          spellCheck={false}
          placeholder="name@example.com"
          required
        />
      </label>
      <label className="field">
        كلمة السر
        <input
          type="password"
          value={password}
          onChange={(event) => setPassword(event.target.value)}
          autoComplete="current-password"
          minLength={8}
          required
        />
      </label>
      {error ? <div className="notice warn">{error}</div> : null}
      <button className="primary-btn" type="submit" disabled={busy || !username.trim() || password.length < 8}>
        {busy ? 'لحظة…' : 'تسجيل الدخول'}
      </button>
      <p className="muted small">
        كلمة السر بتتكتب من جهاز الفرع الرئيسي: إعدادات الجهاز ← «حساب المالك على الموقع». مفيش استرجاع بكلمة سر
        هنا، لأنها مش متخزنة على الموقع نص صريح.
      </p>
    </form>
  )
}

function BranchCodeForm() {
  const [code, setCode] = useState('')
  const [password, setPassword] = useState('')
  const { busy, error, run } = useLogin()

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    await run(
      'dashboard_login_branch',
      { p_code: code.trim(), p_password: password },
      (result) => result.branch?.name || code.trim().toUpperCase()
    )
  }

  return (
    <form className="loginform" onSubmit={submit}>
      <p className="muted">كود الفرع بيفتح الفرع ده لوحده. عندك أكتر من فرع؟ ادخل باسم المستخدم بدل الكود.</p>
      <label className="field">
        كود الفرع
        <input
          value={code}
          onChange={(event) => setCode(event.target.value)}
          autoComplete="off"
          dir="ltr"
          spellCheck={false}
          placeholder="BR-XXXX0000"
          required
        />
      </label>
      <label className="field">
        كلمة السر
        <input
          type="password"
          value={password}
          onChange={(event) => setPassword(event.target.value)}
          autoComplete="current-password"
          minLength={8}
          required
        />
      </label>
      {error ? <div className="notice warn">{error}</div> : null}
      <button className="primary-btn" type="submit" disabled={busy || !code.trim() || password.length < 8}>
        {busy ? 'لحظة…' : 'تسجيل الدخول'}
      </button>
    </form>
  )
}
