import { useState, type FormEvent } from 'react'
import { Card, CardHead } from './ui'
import { changeOwnerPassword } from '../lib/ownerAuth'
import { readSession } from '../lib/session'

/**
 * تغيير كلمة سر المالك من داخل الموقع.
 *
 * الكلمة بتتغير على حساب الموقع وعلى حساب Auth مع بعض، فالدخول بكود المطعم
 * أو باسم المستخدم أو بالإيميل بيفضل بكلمة واحدة. باقي الأجهزة اللي داخلة
 * بتخرج، والجهاز اللي بيعمل التغيير بيفضل داخل.
 */
export function PasswordCard() {
  const [current, setCurrent] = useState('')
  const [next, setNext] = useState('')
  const [confirm, setConfirm] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [done, setDone] = useState(false)

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    const session = readSession()
    if (!session) return
    if (next !== confirm) {
      setError('كلمة السر الجديدة مش زي تأكيدها.')
      return
    }
    setBusy(true)
    setError('')
    const result = await changeOwnerPassword(session.token, current, next)
    setBusy(false)
    if (!result.ok) {
      setError(result.error || 'مقدرناش نغيّر كلمة السر.')
      return
    }
    setDone(true)
    setCurrent('')
    setNext('')
    setConfirm('')
  }

  return (
    <Card>
      <CardHead title="كلمة السر" tag="حساب المالك" />
      {done ? (
        <div className="notice ok">
          كلمة السر اتغيرت. أي جهاز تاني كان داخل بحسابك خرج، والجهاز ده لسه داخل. استخدم الكلمة الجديدة من
          المرة الجاية.
        </div>
      ) : (
        <p className="muted">
          غيّر كلمة سر حسابك. الكلمة دي هي نفسها اللي بتدخل بيها بكود المطعم أو باسم المستخدم أو بالإيميل.
        </p>
      )}
      <form className="loginform" onSubmit={submit}>
        <label className="field">
          كلمة السر الحالية
          <input
            type="password"
            value={current}
            onChange={(event) => setCurrent(event.target.value)}
            autoComplete="current-password"
            required
          />
        </label>
        <label className="field">
          كلمة السر الجديدة
          <input
            type="password"
            value={next}
            onChange={(event) => setNext(event.target.value)}
            autoComplete="new-password"
            minLength={8}
            required
          />
        </label>
        <label className="field">
          تأكيد كلمة السر الجديدة
          <input
            type="password"
            value={confirm}
            onChange={(event) => setConfirm(event.target.value)}
            autoComplete="new-password"
            minLength={8}
            required
          />
        </label>
        {error ? <div className="notice warn">{error}</div> : null}
        <button
          className="primary-btn"
          type="submit"
          disabled={busy || current.length < 1 || next.length < 8 || confirm.length < 8}
        >
          {busy ? 'لحظة…' : 'غيّر كلمة السر'}
        </button>
      </form>
      <p className="muted small">
        نسيتها خالص؟ اعمل حساب جديد، وضيف الفرع من «إضافة فرع» بكود المطعم وكود الفرع، وكل حاجة ترجع للحساب
        الجديد.
      </p>
    </Card>
  )
}
