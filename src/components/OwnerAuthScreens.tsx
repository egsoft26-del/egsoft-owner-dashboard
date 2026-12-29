import { useEffect, useState, type FormEvent, type ReactNode } from 'react'
import { supabase } from '../lib/supabase'
import {
  linkRestaurant,
  registerOwner,
  requestPasswordReset,
  resetRequestState,
  type BranchRow
} from '../lib/ownerAuth'

/**
 * شاشات حساب المالك: التسجيل، استرجاع كلمة السر، وربط المطعم.
 *
 * استرجاع كلمة السر مابيبعتش إيميل ولا كود. الطلب بيروح للجهاز الرئيسي بتاع
 * المطعم (أول فرع، الجهاز المعتمد عليه)، وصاحب المطعم بيغيّر كلمة السر من
 * حقل «حساب المالك على الموقع» اللي موجود أصلًا في إعدادات الجهاز.
 */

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
            : /weak.?password|at least \d+ char/i.test(authError.message)
              ? 'كلمة السر ضعيفة. لازم 10 حروف على الأقل.'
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

    // مشروع Supabase الجديد بيطلب تأكيد الإيميل افتراضيًا، فالتسجيل بيرجع من غير جلسة،
    // والدوال بعد كده بترفض لأن المستخدم لسه مش مسجّل دخول. لازم نقول السبب صريح.
    if (!data.session) {
      setError(
        'مشروع Supabase لسه بيطلب تأكيد الإيميل، فالحساب مش بيتعمل. قفل الخيار ده الأول: ' +
          'Authentication → Sign In / Providers → Email → Confirm email = Off، وبعدها اعمل الحساب تاني.'
      )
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
            minLength={10}
            required
          />
        </label>
        <p className="muted small">كلمة السر 10 حروف على الأقل، ويفضل تحط فيها أرقام وحروف كبيرة وصغيرة.</p>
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
          disabled={busy || !fullName.trim() || !mobile.trim() || username.trim().length < 3 || password.length < 10 || !email.trim()}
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
  const [identifier, setIdentifier] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [request, setRequest] = useState<{
    id: string
    branch: string
    device?: string | null
    expiresAt?: string
  } | null>(null)
  const [waiting, setWaiting] = useState(true)

  // بعد ما الطلب يتبعت، الموقع بيسأل كل خمس ثواني: الجهاز غيّر كلمة السر؟
  useEffect(() => {
    if (!request) return
    let alive = true
    const tick = async () => {
      const state = await resetRequestState(request.id)
      if (!alive) return
      if (state.ok && state.state === 'done') {
        setWaiting(false)
        onDone('كلمة السر اتغيرت من الجهاز الرئيسي. ادخل بكلمة السر الجديدة.')
        return
      }
      if (state.ok && state.state === 'expired') {
        setWaiting(false)
        setError('الطلب انتهت مدته. اطلب تاني من هنا.')
        setRequest(null)
      }
    }
    void tick()
    const timer = window.setInterval(() => void tick(), 5000)
    return () => {
      alive = false
      window.clearInterval(timer)
    }
  }, [request, onDone])

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError('')
    const result = await requestPasswordReset(identifier)
    setBusy(false)
    if (!result.ok || !result.request_id) {
      setError(result.error ?? 'مقدرناش نبعت الطلب.')
      return
    }
    setRequest({
      id: result.request_id,
      branch: result.branch_name ?? '',
      device: result.device_label,
      expiresAt: result.expires_at
    })
  }

  if (request) {
    return (
      <Card>
        <h1>الطلب راح للجهاز الرئيسي</h1>
        <div className="notice info">
          بعتنا طلب استعادة كلمة السر لجهاز {request.branch || 'المطعم'} الرئيسي
          {request.device ? ` (${request.device})` : ''}. مفيش إيميل ولا كود بيتبعت.
        </div>
        <p className="muted">
          افتح تطبيق الكاشير على الجهاز الرئيسي. هيظهرلك فيه تنبيه إن فيه طلب استعادة، وتغيّر كلمة السر من
          «إعدادات الجهاز» ← «حساب المالك على الموقع». أول ما تحفظها، هتشتغل هنا على طول.
        </p>
        {waiting ? <p className="muted small">مستنيين الجهاز يغيّر كلمة السر…</p> : null}
        {error ? <div className="notice warn">{error}</div> : null}
        <button className="primary-btn" type="button" onClick={onBack}>
          رجوع لتسجيل الدخول
        </button>
      </Card>
    )
  }

  return (
    <Card>
      <h1>نسيت كلمة السر</h1>
      <p className="muted">
        اكتب إيميلك أو اسم المستخدم أو كود المطعم. الطلب بيروح للجهاز الرئيسي بتاع مطعمك، وهناك بتغيّر كلمة السر.
        مفيش إيميل ولا كود بيتبعت.
      </p>
      <form className="loginform" onSubmit={submit}>
        <label className="field">
          الإيميل أو اسم المستخدم أو كود المطعم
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
        {error ? <div className="notice warn">{error}</div> : null}
        <button className="primary-btn" type="submit" disabled={busy || !identifier.trim()}>
          {busy ? 'لحظة…' : 'ابعت الطلب للجهاز الرئيسي'}
        </button>
      </form>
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
