import { useState, type FormEvent } from 'react'
import { loginBranch, loginOwner, signInForAdmin, type LoginResult } from '../lib/ownerAuth'
import { saveSession } from '../lib/session'
import { checkTurnstileToken, turnstileEnabled } from '../lib/turnstile'
import { TurnstileWidget } from './TurnstileWidget'

/**
 * الدخول على الموقع بطريقتين من نفس الشاشة:
 *   1) كود المطعم أو اسم المستخدم أو الإيميل + كلمة السر: بيفتح كل فروع المطعم.
 *   2) كود الفرع + كلمة السر: بيفتح الفرع ده لوحده (للفرع اللي لسه مالهوش مالك
 *      على الموقع).
 *
 * الكلمة واحدة في الحالتين: هي كلمة سر حساب الموقع، واللي بتتغير من الإيميل
 * أو من إعدادات جهاز الفرع.
 */

type Tab = 'owner' | 'branch'

export default function SiteLogin({
  onSignup,
  onForgot,
  note,
  prefill
}: {
  onSignup: () => void
  onForgot: () => void
  note?: string
  prefill?: string
}) {
  const [tab, setTab] = useState<Tab>('owner')

  return (
    <div className="login-wrap">
      <div className="login-card">
        <span className="eyebrow">EGSOFT · OWNER</span>
        <h1>لوحة تحكم المالك</h1>
        {note ? <div className="notice info">{note}</div> : null}
        <div className="logintabs" role="tablist" aria-label="طريقة الدخول">
          <button
            type="button"
            role="tab"
            aria-selected={tab === 'owner'}
            className={`logintab ${tab === 'owner' ? 'on' : ''}`}
            onClick={() => setTab('owner')}
          >
            المطعم أو اسم المستخدم
          </button>
          <button
            type="button"
            role="tab"
            aria-selected={tab === 'branch'}
            className={`logintab ${tab === 'branch' ? 'on' : ''}`}
            onClick={() => setTab('branch')}
          >
            كود فرع
          </button>
        </div>
        {tab === 'owner' ? (
          <OwnerForm onSignup={onSignup} onForgot={onForgot} prefill={prefill} />
        ) : (
          <BranchCodeForm />
        )}
      </div>
    </div>
  )
}

function useLogin() {
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  const finish = async (result: LoginResult, password: string, fallbackLabel: string, kind: 'owner' | 'branch') => {
    saveSession({
      token: String(result.token),
      kind,
      label: result.username || result.branch?.name || fallbackLabel,
      branches: Number(result.branches ?? 1),
      expiresAt: String(result.expires_at ?? ''),
      shopCode: result.shop_code ?? undefined,
      shopName: result.shop_name ?? undefined,
      email: result.email ?? undefined
    })
    // نفس الكلمة بتفتح حساب Auth كمان (صفحة صاحب النظام)، ولو مختلفة اللوحة بتشتغل عادي.
    if (kind === 'owner' && result.email) await signInForAdmin(result.email, password)
    // المصدر بيتحدد وقت تحميل الصفحة، فبنعيد التحميل عشان اللوحة تفتح على الجلسة الجديدة
    window.location.reload()
  }

  return { busy, error, setError, setBusy, finish }
}

function OwnerForm({
  onSignup,
  onForgot,
  prefill
}: {
  onSignup: () => void
  onForgot: () => void
  prefill?: string
}) {
  const [identifier, setIdentifier] = useState(prefill ?? '')
  const [password, setPassword] = useState('')
  const [captcha, setCaptcha] = useState<string | null>(null)
  const [captchaRound, setCaptchaRound] = useState(0)
  const { busy, error, setError, setBusy, finish } = useLogin()
  // التأكيد بيتطلب بس لما المفتاح العام يكون متظبط في البناء
  const captchaReady = !turnstileEnabled() || Boolean(captcha)

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!captchaReady) {
      setError('استنى ثانية لحد ما التأكيد يخلص.')
      return
    }
    setBusy(true)
    setError('')
    if (!(await checkTurnstileToken(captcha ?? ''))) {
      setBusy(false)
      setCaptchaRound((round) => round + 1)
      setError('التأكيد مش مظبوط. جرّب تاني.')
      return
    }
    const result = await loginOwner(identifier, password)
    if (!result.ok || !result.token) {
      setError(result.error || 'مقدرناش ندخّلك. راجع البيانات.')
      setCaptchaRound((round) => round + 1)
      setBusy(false)
      return
    }
    await finish(result, password, identifier.trim(), 'owner')
  }

  return (
    <form className="loginform" onSubmit={submit}>
      <p className="muted">
        كود المطعم هو اللي بيفتح كل فروعك مرة واحدة. تقدر تدخل باسم المستخدم أو بالإيميل بدله، كله بنفس كلمة السر.
      </p>
      <label className="field">
        كود المطعم أو اسم المستخدم أو الإيميل
        <input
          value={identifier}
          onChange={(event) => setIdentifier(event.target.value)}
          autoComplete="username"
          dir="ltr"
          spellCheck={false}
          placeholder="A3F9C21B7D"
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
      <TurnstileWidget onToken={setCaptcha} resetKey={captchaRound} />
      <button
        className="primary-btn"
        type="submit"
        disabled={busy || !identifier.trim() || password.length < 8 || !captchaReady}
      >
        {busy ? 'لحظة…' : 'تسجيل الدخول'}
      </button>
      <button type="button" className="linkbtn" onClick={onForgot}>
        نسيت كلمة السر؟
      </button>
      <button type="button" className="linkbtn" onClick={onSignup}>
        مفيش حساب؟ اعمل حساب جديد
      </button>
    </form>
  )
}

function BranchCodeForm() {
  const [code, setCode] = useState('')
  const [password, setPassword] = useState('')
  const [captcha, setCaptcha] = useState<string | null>(null)
  const [captchaRound, setCaptchaRound] = useState(0)
  const { busy, error, setError, setBusy, finish } = useLogin()
  const captchaReady = !turnstileEnabled() || Boolean(captcha)

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!captchaReady) {
      setError('استنى ثانية لحد ما التأكيد يخلص.')
      return
    }
    setBusy(true)
    setError('')
    if (!(await checkTurnstileToken(captcha ?? ''))) {
      setBusy(false)
      setCaptchaRound((round) => round + 1)
      setError('التأكيد مش مظبوط. جرّب تاني.')
      return
    }
    const result = await loginBranch(code, password)
    if (!result.ok || !result.token) {
      setError(result.error || 'مقدرناش ندخّلك. راجع البيانات.')
      setCaptchaRound((round) => round + 1)
      setBusy(false)
      return
    }
    await finish(result, password, code.trim().toUpperCase(), 'branch')
  }

  return (
    <form className="loginform" onSubmit={submit}>
      <p className="muted">
        كود الفرع بيفتح الفرع ده لوحده. عايز كل فروعك مع بعض؟ ادخل بكود المطعم أو باسم المستخدم.
      </p>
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
      <TurnstileWidget onToken={setCaptcha} resetKey={captchaRound} />
      <button
        className="primary-btn"
        type="submit"
        disabled={busy || !code.trim() || password.length < 8 || !captchaReady}
      >
        {busy ? 'لحظة…' : 'تسجيل الدخول'}
      </button>
    </form>
  )
}
