import { useState, type FormEvent, type ReactNode } from 'react'
import { supabase } from '../lib/supabase'
import {
  linkRestaurant,
  registerOwner,
  requestResetCode,
  setNewPassword,
  syncOwnerPassword,
  verifyResetCode,
  type BranchRow
} from '../lib/ownerAuth'

/**
 * شاشات حساب المالك: التسجيل، استرجاع كلمة السر بكود على الإيميل، وربط المطعم.
 *
 * استرجاع كلمة السر محتاج إيميل مرسل متظبط على السيرفر (SMTP). لحد ما يتظبط،
 * VITE_EMAIL_RESET مش متحدد، والشاشة بتقول الحقيقة بدل ما تدّعي إنها بعتت كود.
 */
export const EMAIL_RESET_ENABLED = import.meta.env.VITE_EMAIL_RESET === '1'

function Card({ children }: { children: ReactNode }) {
  return (
    <div className="login-wrap">
      <div className="login-card">
        <span className="eyebrow">EGSOFT · OWNER</span>
        {children}
      </div>
    </div>
  )
}

/* ------------------------------- التسجيل ------------------------------- */

export function SignupScreen({
  onRegistered,
  onBack
}: {
  onRegistered: (account: { username: string; password: string; email: string }) => void
  onBack: () => void
}) {
  const [fullName, setFullName] = useState('')
  const [mobile, setMobile] = useState('')
  const [username, setUsername] = useState('')
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!supabase) {
      setError('إعدادات Supabase ناقصة على الموقع.')
      return
    }
    setBusy(true)
    setError('')

    const { data, error: authError } = await supabase.auth.signUp({
      email: email.trim(),
      password
    })

    if (authError) {
      setError(
        /already registered|already exists|user already/i.test(authError.message)
          ? 'الإيميل ده معمول بيه حساب قبل كده. سجّل دخول، أو استرجع كلمة السر.'
          : /rate limit|too many/i.test(authError.message)
            ? 'محاولات كتير في وقت قصير. استنى شوية وجرّب تاني.'
            : authError.message
      )
      setBusy(false)
      return
    }

    // الإيميل موجود قبل كده: Supabase بيرجع مستخدم من غير أي هوية
    if (data.user && (data.user.identities?.length ?? 0) === 0) {
      setError('الإيميل ده معمول بيه حساب قبل كده. سجّل دخول، أو استرجع كلمة السر.')
      setBusy(false)
      return
    }

    const result = await registerOwner({ fullName, mobile, username, password })

    if (!result.ok) {
      setError(result.error || 'مقدرناش نعمل حسابك على الموقع.')
      setBusy(false)
      return
    }

    setBusy(false)
    onRegistered({ username: username.trim(), password, email: email.trim() })
  }

  return (
    <Card>
      <h1>حساب جديد</h1>
      <p className="muted">
        الاسم والموبايل بيتكتبوا مرة واحدة. اسم المستخدم هو اللي هتدخل بيه، وكود المطعم اللي هتكتبه بعد كده
        هو اللي بيفتح كل فروعك.
      </p>
      <form className="loginform" onSubmit={submit}>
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
            dir="ltr"
            required
          />
        </label>
        <label className="field">
          اسم المستخدم
          <input
            value={username}
            onChange={(event) => setUsername(event.target.value)}
            autoComplete="username"
            dir="ltr"
            spellCheck={false}
            minLength={3}
            placeholder="nader"
            required
          />
        </label>
        <label className="field">
          كلمة السر
          <input
            type="password"
            value={password}
            onChange={(event) => setPassword(event.target.value)}
            autoComplete="new-password"
            minLength={8}
            required
          />
        </label>
        <label className="field">
          الإيميل
          <input
            type="email"
            value={email}
            onChange={(event) => setEmail(event.target.value)}
            autoComplete="email"
            dir="ltr"
            required
          />
        </label>
        <p className="muted small">الإيميل ده اللي هيوصلك عليه كود استرجاع كلمة السر لو نسيتها.</p>
        {error ? <div className="notice warn">{error}</div> : null}
        <button
          className="primary-btn"
          type="submit"
          disabled={busy || !fullName.trim() || !mobile.trim() || username.trim().length < 3 || password.length < 8 || !email.trim()}
        >
          {busy ? 'لحظة…' : 'إنشاء الحساب'}
        </button>
        <button type="button" className="linkbtn" onClick={onBack}>
          عندي حساب؟ سجّل دخول
        </button>
      </form>
    </Card>
  )
}

/* --------------------------- استرجاع كلمة السر --------------------------- */

export function ResetScreen({ onDone, onBack }: { onDone: (note: string) => void; onBack: () => void }) {
  const [step, setStep] = useState<'email' | 'code' | 'password'>('email')
  const [email, setEmail] = useState('')
  const [code, setCode] = useState('')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [info, setInfo] = useState('')

  const sendCode = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError('')
    const result = await requestResetCode(email)
    setBusy(false)
    if (!result.ok) {
      setError(result.error ?? 'مقدرناش نبعت الكود.')
      return
    }
    setInfo(`لو الإيميل ${email.trim()} مسجل عندنا، هيوصلك عليه كود من 8 أرقام دلوقتي.`)
    setStep('code')
  }

  const checkCode = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError('')
    const result = await verifyResetCode(email, code)
    setBusy(false)
    if (!result.ok) {
      setError(result.error ?? 'الكود غلط.')
      return
    }
    setStep('password')
  }

  const savePassword = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError('')
    const result = await setNewPassword(password)
    if (!result.ok) {
      setBusy(false)
      setError(result.error ?? 'مقدرناش نغيّر كلمة السر.')
      return
    }
    const synced = await syncOwnerPassword()
    await supabase?.auth.signOut()
    setBusy(false)
    if (!synced.ok) {
      onDone('كلمة السر اتغيرت، بس الحساب ده مش مربوط بحساب على الموقع. اعمل حساب جديد بنفس اسم المستخدم.')
      return
    }
    onDone('كلمة السر اتغيرت. ادخل باسم المستخدم أو بكود المطعم، وبكلمة السر الجديدة.')
  }

  if (!EMAIL_RESET_ENABLED) {
    return (
      <Card>
        <h1>نسيت كلمة السر</h1>
        <div className="notice warn">
          استرجاع كلمة السر بالإيميل لسه مش متظبط على السيرفر، فمفيش كود بيتبعت دلوقتي.
        </div>
        <p className="muted">
          بدلها دلوقتي: افتح تطبيق الكاشير على جهاز الفرع ← إعدادات الجهاز ← «حساب المالك على الموقع»، وغيّر كلمة
          السر من هناك. نفس الكلمة بتنفع على الموقع.
        </p>
        <button className="primary-btn" type="button" onClick={onBack}>
          رجوع لتسجيل الدخول
        </button>
      </Card>
    )
  }

  return (
    <Card>
      <h1>نسيت كلمة السر</h1>
      {step === 'email' ? (
        <form className="loginform" onSubmit={sendCode}>
          <p className="muted">اكتب إيميلك، وهنبعتلك كود من 8 أرقام تغيّر بيه كلمة السر.</p>
          <label className="field">
            الإيميل
            <input
              type="email"
              value={email}
              onChange={(event) => setEmail(event.target.value)}
              autoComplete="email"
              dir="ltr"
              required
            />
          </label>
          {error ? <div className="notice warn">{error}</div> : null}
          <button className="primary-btn" type="submit" disabled={busy || !email.trim()}>
            {busy ? 'لحظة…' : 'ابعت الكود'}
          </button>
        </form>
      ) : null}

      {step === 'code' ? (
        <form className="loginform" onSubmit={checkCode}>
          {info ? <div className="notice info">{info}</div> : null}
          <label className="field">
            الكود
            <input
              value={code}
              onChange={(event) => setCode(event.target.value.replace(/\D/g, '').slice(0, 8))}
              inputMode="numeric"
              autoComplete="one-time-code"
              dir="ltr"
              placeholder="00000000"
              required
            />
          </label>
          {error ? <div className="notice warn">{error}</div> : null}
          <button className="primary-btn" type="submit" disabled={busy || code.length < 6}>
            {busy ? 'لحظة…' : 'تحقق من الكود'}
          </button>
          <button
            type="button"
            className="linkbtn"
            onClick={() => {
              setStep('email')
              setError('')
              setInfo('')
            }}
          >
            مفيش كود؟ ابعت تاني
          </button>
        </form>
      ) : null}

      {step === 'password' ? (
        <form className="loginform" onSubmit={savePassword}>
          <p className="muted">الكود صح. اكتب كلمة السر الجديدة.</p>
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
      ) : null}

      <button type="button" className="linkbtn" onClick={onBack}>
        رجوع لتسجيل الدخول
      </button>
    </Card>
  )
}

/* ----------------------------- ربط المطعم ----------------------------- */

export function LinkScreen({
  onLinked,
  onSkip
}: {
  onLinked: (shop: { name: string; code: string; branches: BranchRow[] }) => void
  onSkip: () => void
}) {
  const [code, setCode] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError('')
    const result = await linkRestaurant(code)
    setBusy(false)
    if (!result.ok || !result.shop_code) {
      setError(result.error || 'مقدرناش نربط المطعم بالكود ده.')
      return
    }
    onLinked({
      name: result.shop_name ?? '',
      code: result.shop_code,
      branches: (result.branches ?? []) as BranchRow[]
    })
  }

  return (
    <Card>
      <h1>عندك فروع تانية؟</h1>
      <p className="muted">
        اكتب كود المطعم اللي ظهر في شاشة التسطيب. الكود ده واحد لكل المطعم، وكل فرع ليه كود فرعي تحته، فكل
        فروعه هتظهر على حسابك مرة واحدة.
      </p>
      <form className="loginform" onSubmit={submit}>
        <label className="field">
          كود المطعم
          <input
            value={code}
            onChange={(event) => setCode(event.target.value)}
            autoComplete="off"
            dir="ltr"
            spellCheck={false}
            placeholder="A3F9C21B7D"
            required
          />
        </label>
        {error ? <div className="notice warn">{error}</div> : null}
        <button className="primary-btn" type="submit" disabled={busy || !code.trim()}>
          {busy ? 'لحظة…' : 'اربط المطعم'}
        </button>
      </form>
      <button type="button" className="linkbtn" onClick={onSkip}>
        لسه معنديش مطعم، هستطب بعدين
      </button>
    </Card>
  )
}

export function LinkedCard({
  shop,
  onOpen,
  onBack
}: {
  shop: { name: string; code: string; branches: BranchRow[] }
  onOpen: () => void
  onBack: () => void
}) {
  return (
    <Card>
      <h1>«{shop.name || 'مطعمك'}» بقى على حسابك</h1>
      <div className="field">
        كود المطعم
        <code className="keybox" dir="ltr">
          {shop.code}
        </code>
      </div>
      <div className="notice info">
        {shop.branches.length
          ? `الفروع اللي تحت المطعم: ${shop.branches.length}. كلها هتفتح مع حسابك.`
          : 'لسه مفيش فرع رفع بياناته. أول ما جهاز فرع يشتغل تحت الكود ده هيظهر هنا لوحده.'}
      </div>
      {shop.branches.map((branch) => (
        <div className="kv" key={branch.id}>
          <span>{branch.name}</span>
          <b dir="ltr">{branch.code || 'بدون كود'}</b>
        </div>
      ))}
      <button className="primary-btn" type="button" onClick={onOpen}>
        افتح اللوحة
      </button>
      <button type="button" className="linkbtn" onClick={onBack}>
        رجوع
      </button>
    </Card>
  )
}
