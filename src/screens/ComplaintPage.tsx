import { useEffect, useState, type FormEvent } from 'react'
import { RatingFace } from '../components/RatingFace'
import { TurnstileWidget } from '../components/TurnstileWidget'
import { checkTurnstileToken, turnstileEnabled } from '../lib/turnstile'
import {
  RATING_LABELS,
  REASON_CODES,
  REASON_LABELS,
  loadComplaintShop,
  submitComplaint,
  type ComplaintReason,
  type ComplaintShop
} from '../lib/complaints'
import { complaintTokenFromAddress } from '../lib/route'

/**
 * صفحة الشكوى اللي الزائر بيفتحها من الكود اللي على الفاتورة.
 * الصفحة عامة: من غير تسجيل دخول ومن غير أي بيانات عن العميل غير اللي بيكتبه بنفسه.
 * أول حاجة بتقول اسم المكان، عشان اللي فاتحها يعرف إنه في المكان الصح.
 */
export function ComplaintPage() {
  const [token] = useState(complaintTokenFromAddress())
  const [shop, setShop] = useState<ComplaintShop | null>(null)
  const [loading, setLoading] = useState(true)
  const [rating, setRating] = useState<number | null>(null)
  const [reason, setReason] = useState<ComplaintReason | null>(null)
  const [body, setBody] = useState('')
  const [phone, setPhone] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [done, setDone] = useState(false)
  const [captcha, setCaptcha] = useState<string | null>(null)
  const [captchaRound, setCaptchaRound] = useState(0)
  const captchaReady = !turnstileEnabled() || Boolean(captcha)

  useEffect(() => {
    if (!token) {
      setLoading(false)
      setError('الرابط مش مظبوط.')
      return
    }
    let cancelled = false
    void loadComplaintShop(token).then((result) => {
      if (cancelled) return
      setLoading(false)
      if (!result.ok) {
        setError(result.error ?? 'الصفحة مش متاحة دلوقتي.')
        return
      }
      setShop(result)
    })
    return () => {
      cancelled = true
    }
  }, [token])

  useEffect(() => {
    if (shop?.shop_name) document.title = `${shop.shop_name} — رأيك يهمنا`
  }, [shop?.shop_name])

  const canSend = Boolean(rating || reason || body.trim()) && !busy && captchaReady

  const send = async (event: FormEvent) => {
    event.preventDefault()
    if (!canSend) return
    setBusy(true)
    setError('')
    // التوكن بيتأكد على السيرفر قبل ما الشكوى تروح للقاعدة
    if (!(await checkTurnstileToken(captcha ?? ''))) {
      setBusy(false)
      setCaptchaRound((round) => round + 1)
      setError('التأكيد مش مظبوط. جرّب تاني.')
      return
    }
    const result = await submitComplaint(token, { rating, reason, body, phone })
    setBusy(false)
    if (!result.ok) {
      setCaptchaRound((round) => round + 1)
      setError(result.error ?? 'الشكوى مابعتتش. جرّب تاني.')
      return
    }
    setDone(true)
    window.scrollTo({ top: 0 })
  }

  const startAgain = () => {
    setDone(false)
    setRating(null)
    setReason(null)
    setBody('')
    setPhone('')
    setError('')
    setCaptcha(null)
    setCaptchaRound((round) => round + 1)
  }

  if (loading) {
    return (
      <div className="cmp-page">
        <div className="cmp-shell">
          <p className="cmp-loading">لحظة…</p>
        </div>
      </div>
    )
  }

  if (!shop?.ok) {
    return (
      <div className="cmp-page">
        <div className="cmp-shell">
          <div className="cmp-card">
            <h1 className="cmp-title">الرابط مش مظبوط</h1>
            <p className="cmp-hint">{error || 'الصفحة دي مش متاحة دلوقتي.'}</p>
          </div>
        </div>
      </div>
    )
  }

  const shopName = shop.shop_name || 'المكان'

  return (
    <div className="cmp-page">
      <header className="cmp-head">
        <span className="cmp-eyebrow">رأيك يهمنا</span>
        <h1 className="cmp-title">{shopName}</h1>
        {shop.branch_name ? <p className="cmp-branch">{shop.branch_name}</p> : null}
      </header>

      <main className="cmp-shell">
        {done ? (
          <div className="cmp-card cmp-done">
            <span className="cmp-done-mark" aria-hidden="true">
              ✓
            </span>
            <h2>وصلتنا شكوتك</h2>
            <p className="cmp-hint">
              شكراً إنك قلت لنا. صاحب {shopName} هيشوف اللي كتبته، وده اللي بيساعدنا نصلّح.
            </p>
            <button type="button" className="cmp-linkbtn" onClick={startAgain}>
              اكتب حاجة تانية
            </button>
          </div>
        ) : (
          <form className="cmp-card" onSubmit={send}>
            <h2 className="cmp-question">إزاي كانت تجربتك معانا النهاردة؟</h2>
            <p className="cmp-hint">اختار تقييم أو سبب، واللي تحب تحكيه اكتبه تحت.</p>

            <div className="cmp-faces" role="group" aria-label="التقييم">
              {[1, 2, 3, 4, 5].map((value) => (
                <button
                  key={value}
                  type="button"
                  className={`cmp-face ${rating === value ? 'on' : ''}`}
                  onClick={() => setRating(rating === value ? null : value)}
                  aria-pressed={rating === value}
                >
                  <span className="cmp-face-emoji">
                    <RatingFace value={value} />
                  </span>
                  <span className="cmp-face-label">{RATING_LABELS[value]}</span>
                </button>
              ))}
            </div>

            <div className="cmp-chips" role="group" aria-label="سبب الشكوى">
              {REASON_CODES.map((code) => (
                <button
                  key={code}
                  type="button"
                  className={`cmp-chip ${reason === code ? 'on' : ''}`}
                  onClick={() => setReason(reason === code ? null : code)}
                  aria-pressed={reason === code}
                >
                  {REASON_LABELS[code]}
                </button>
              ))}
            </div>

            <label className="cmp-field">
              احكيلنا حصل إيه
              <textarea
                value={body}
                onChange={(event) => setBody(event.target.value.slice(0, 1000))}
                rows={4}
                placeholder="مثال: الأكل وصل بارد والانتظار كان طويل"
              />
              <small className="cmp-count" dir="ltr">
                {body.length} / 1000
              </small>
            </label>

            <label className="cmp-field">
              رقمك (اختياري)
              <input
                value={phone}
                onChange={(event) => setPhone(event.target.value.slice(0, 20))}
                inputMode="tel"
                autoComplete="tel"
                placeholder="لو تحب نتواصل معاك"
              />
            </label>

            {error ? <div className="cmp-error">{error}</div> : null}

            <TurnstileWidget onToken={setCaptcha} resetKey={captchaRound} />

            <button type="submit" className="cmp-submit" disabled={!canSend}>
              {busy ? 'بنبعت…' : 'ابعت الشكوى'}
            </button>
            <p className="cmp-foot-note">الشكوى بتروح لصاحب المكان على طول، ومحدش بيشوفها غير هو.</p>
          </form>
        )}
      </main>

      <footer className="cmp-foot">
        <span>{shopName}</span>
        <span>شكراً إنك ساعدتنا نبقى أحسن</span>
      </footer>
    </div>
  )
}
