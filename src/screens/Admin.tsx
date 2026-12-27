import { useCallback, useEffect, useState, type FormEvent } from 'react'
import { Card, CardHead, Empty } from '../components/ui'
import { issueCode, listCodes, type IssuedCode } from '../lib/admin'
import { setShopInstallRequired } from '../lib/install'
import { shortDayLabel } from '../lib/format'
import { DevicesCard } from './DevicesCard'

function monthKey(date: Date): string {
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}`
}

function monthLabel(value: string): string {
  const [year, month] = value.split('-')
  const date = new Date(Number(year), Number(month) - 1, 1)
  return date.toLocaleDateString('ar-EG-u-nu-latn', { month: 'long', year: 'numeric' })
}

function dateLabel(value: string): string {
  const parts = value.split('-')
  if (parts.length !== 3) return value || '—'
  const date = new Date(Number(parts[0]), Number(parts[1]) - 1, Number(parts[2]))
  if (Number.isNaN(date.getTime())) return value
  return date.toLocaleDateString('ar-EG-u-nu-latn', { day: 'numeric', month: 'long', year: 'numeric' })
}

function stampLabel(value: string): string {
  const date = new Date(value)
  if (Number.isNaN(date.getTime())) return '—'
  const time = date.toLocaleTimeString('ar-EG-u-nu-latn', { hour: 'numeric', minute: '2-digit' })
  return `${shortDayLabel(date.toISOString().slice(0, 10))} · ${time}`
}

export function AdminScreen() {
  const [branchCode, setBranchCode] = useState('')
  const [month, setMonth] = useState(monthKey(new Date()))
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [issued, setIssued] = useState<{ code: string; expiresOn?: string; branchFound?: boolean } | null>(null)
  const [copied, setCopied] = useState(false)
  const [rows, setRows] = useState<IssuedCode[]>([])
  const [shopCode, setShopCode] = useState('')
  const [installNote, setInstallNote] = useState('')
  const [installBusy, setInstallBusy] = useState(false)
  const [loadingRows, setLoadingRows] = useState(true)

  const reload = useCallback(async () => {
    setLoadingRows(true)
    const result = await listCodes()
    setRows(result.rows)
    if (result.error) setError(result.error)
    setLoadingRows(false)
  }, [])

  useEffect(() => {
    void reload()
  }, [reload])

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError('')
    setIssued(null)
    setCopied(false)
    const result = await issueCode(branchCode, month)
    setBusy(false)
    if (!result.ok) {
      setError(result.error ?? 'مقدرناش نصدر الكود.')
      return
    }
    setIssued({ code: result.code ?? '', expiresOn: result.expiresOn, branchFound: result.branchFound })
    await reload()
  }

  const copy = async () => {
    if (!issued?.code) return
    try {
      await navigator.clipboard.writeText(issued.code)
      setCopied(true)
      window.setTimeout(() => setCopied(false), 2500)
    } catch {
      setError('النسخ مش متاح في المتصفح ده. حدد الكود وانسخه بإيدك.')
    }
  }

  const toggleInstall = async (on: boolean) => {
    setInstallBusy(true)
    setInstallNote('')
    const result = await setShopInstallRequired(shopCode, on)
    setInstallBusy(false)
    setInstallNote(
      result.ok
        ? on
          ? 'بقى مطلوب كود تنصيب للمتجر ده: التطبيق مش هيقدر يعمل فرع جديد بكود المتجر لوحده.'
          : 'شرط كود التنصيب اتقفل للمتجر ده. رجع زي الأول.'
        : (result.error ?? 'مقدرناش نغيّر الإعداد.')
    )
  }

  return (
    <div className="stack">
      <Card>
        <CardHead title="إصدار كود اشتراك" tag="صفحة صاحب النظام" />
        <p className="muted small">
          اكتب كود الفرع والشهر، وخد الكود وابعته لصاحب المطعم. الكود ده بيشتغل من غير إنترنت على جهاز الفرع،
          وبينتهي في آخر يوم في الشهر اللي اخترته.
        </p>
        <form onSubmit={submit}>
          <label className="field">
            كود الفرع
            <input
              value={branchCode}
              onChange={(event) => setBranchCode(event.target.value)}
              placeholder="TST184"
              autoComplete="off"
              required
            />
          </label>
          <label className="field">
            الشهر
            <input type="month" value={month} onChange={(event) => setMonth(event.target.value)} required />
          </label>
          <button className="primary-btn" type="submit" disabled={busy || !branchCode || !month}>
            {busy ? 'بنوقّع الكود…' : 'إصدار الكود'}
          </button>
        </form>

        {error ? <div className="notice warn">{error}</div> : null}

        {issued ? (
          <div className="codebox">
            <span className="k">الكود</span>
            <code>{issued.code}</code>
            <div className="codefoot">
              <span>صالح لحد {issued.expiresOn ? dateLabel(issued.expiresOn) : '—'}</span>
              <button type="button" className="secondarybtn" onClick={() => void copy()}>
                {copied ? 'اتنسخ' : 'نسخ الكود'}
              </button>
            </div>
            {issued.branchFound === false ? (
              <div className="notice info">
                الفرع بالكود ده مش موجود في الفروع المربوطة بحسابك. الكود نفسه سليم، بس راجع الكود لو مش متأكد.
              </div>
            ) : null}
          </div>
        ) : null}
      </Card>

      <Card>
        <CardHead title="شرط كود التنصيب" tag="لكل متجر" />
        <p className="muted small">
          مقفول افتراضيًا: أي متجر بيفضل شغال زي ما هو، والتطبيق يقدر يعمل فرع بكود المتجر لوحده. لما تشغّله لمتجر،
          الفروع لازم تتعمل من لوحة المالك وكل فرع ياخد كود تنصيب لمرة واحدة.
        </p>
        <label className="field">
          كود المتجر
          <input value={shopCode} onChange={(event) => setShopCode(event.target.value)} placeholder="EE0819800E" />
        </label>
        <div className="rowline">
          <button
            type="button"
            className="secondarybtn"
            onClick={() => void toggleInstall(true)}
            disabled={installBusy || !shopCode.trim()}
          >
            شغّل الشرط
          </button>
          <button
            type="button"
            className="secondarybtn"
            onClick={() => void toggleInstall(false)}
            disabled={installBusy || !shopCode.trim()}
          >
            اقفله
          </button>
        </div>
        {installNote ? <div className="notice info">{installNote}</div> : null}
      </Card>

      <DevicesCard />

      <Card>
        <CardHead title="الأكواد اللي اتصدرت" tag={`${rows.length} كود`} />
        {loadingRows ? <p className="muted">جارٍ التحميل…</p> : null}
        {!loadingRows && !rows.length ? <Empty text="لسه ما صدرتش أي كود." /> : null}
        {rows.length ? (
          <div className="codelist">
            {rows.map((row) => (
              <div className="coderow" key={row.id}>
                <div className="cl-top">
                  <b>{row.branch_name ?? row.branch_code}</b>
                  <span className={`pill ${row.expired ? 'off' : 'on'}`}>{row.expired ? 'منتهي' : 'ساري'}</span>
                </div>
                <div className="cl-mid">
                  <span>{monthLabel(row.period_month)}</span>
                  <span>لحد {dateLabel(row.expires_on)}</span>
                </div>
                <code className="cl-code">{row.code}</code>
                <div className="cl-foot">
                  <span>اتصدر {stampLabel(row.issued_at)}</span>
                  <span>{row.issued_by_email ?? '—'}</span>
                </div>
              </div>
            ))}
          </div>
        ) : null}
      </Card>
    </div>
  )
}
