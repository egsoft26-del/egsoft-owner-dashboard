import { useState, type FormEvent } from 'react'
import { Card, CardHead } from './ui'
import { linkRestaurantFromSession } from '../lib/ownerAuth'
import { invalidateTokenBranches } from '../data/supabase/tokenSource'
import { readSession } from '../lib/session'

/**
 * كود المطعم في «المزيد»: هو اللي بيتكتب في أي جهاز فرع جديد عشان يبقى تحت
 * نفس المطعم، وهو اللي بيدخل بيه المالك على الموقع لو مش فاكر اسم المستخدم.
 * لو الحساب لسه مش مربوط بمطعم، البطاقة بتبقى شاشة ربط.
 */
export function RestaurantCard({
  shopCode,
  shopName,
  branches
}: {
  shopCode?: string
  shopName?: string
  branches: number
}) {
  const [code, setCode] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [copied, setCopied] = useState(false)

  const session = readSession()

  const copy = async () => {
    if (!shopCode) return
    try {
      await navigator.clipboard.writeText(shopCode)
      setCopied(true)
      window.setTimeout(() => setCopied(false), 1500)
    } catch {
      // المتصفح منع النسخ: الكود مكتوب على الشاشة برضه
    }
  }

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!session) return
    setBusy(true)
    setError('')
    const result = await linkRestaurantFromSession(session.token, code)
    setBusy(false)
    if (!result.ok) {
      setError(result.error || 'مقدرناش نربط المطعم بالكود ده.')
      return
    }
    invalidateTokenBranches()
    window.location.reload()
  }

  if (!shopCode) {
    return (
      <Card>
        <CardHead title="اربط مطعمك" tag="لسه مش مربوط" />
        <p className="muted">
          اكتب كود المطعم اللي ظهر في شاشة التسطيب. أول ما تربطه، كل فروع المطعم هتظهر على حسابك.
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
      </Card>
    )
  }

  return (
    <Card>
      <CardHead title={shopName || 'المطعم'} tag="كود المطعم" />
      <div className="kv">
        <span>كود المطعم</span>
        <b dir="ltr">{shopCode}</b>
      </div>
      <div className="kv">
        <span>الفروع تحته</span>
        <b>{branches} فرع</b>
      </div>
      <button className="linkbtn" type="button" onClick={() => void copy()}>
        {copied ? 'اتنسخ' : 'انسخ الكود'}
      </button>
      <p className="muted small">
        الكود ده واحد لكل المطعم. كل جهاز فرع بيتسطب بيه وبكود فرعي تحته، وكلهم بيظهروا هنا لوحدهم.
      </p>
    </Card>
  )
}
