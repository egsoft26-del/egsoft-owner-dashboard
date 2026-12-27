import { useCallback, useEffect, useState } from 'react'
import { Card, CardHead, Empty } from '../components/ui'
import {
  decideDeviceRequest,
  listBranchDevices,
  listDeviceRequests,
  type BranchDevice,
  type DeviceRequest
} from '../lib/admin'

const stamp = (value: string | null) =>
  value
    ? new Date(value).toLocaleString('ar-EG-u-nu-latn', {
        day: 'numeric',
        month: 'long',
        hour: 'numeric',
        minute: '2-digit'
      })
    : '—'

const STATE_LABEL: Record<string, string> = {
  pending: 'مستني قرار',
  approved: 'اتسلّم',
  refused: 'مرفوض'
}

/**
 * طلبات نقل الأجهزة. الموافقة تسليم مش تصليح: الفرع ده بيقف على الجهاز ده،
 * والتطبيق بيبدأ من الأول كمتجر جديد. الرفض أو عدم الرد بيسيب كل حاجة زي ما هي.
 */
export function DevicesCard() {
  const [requests, setRequests] = useState<DeviceRequest[]>([])
  const [devices, setDevices] = useState<BranchDevice[]>([])
  const [loaded, setLoaded] = useState(false)
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const [confirming, setConfirming] = useState<string | null>(null)
  const [refusing, setRefusing] = useState<string | null>(null)
  const [reason, setReason] = useState('')

  const reload = useCallback(async () => {
    const [req, dev] = await Promise.all([listDeviceRequests(), listBranchDevices()])
    setRequests(req.rows)
    setDevices(dev.rows)
    setError(req.error || dev.error || '')
    setLoaded(true)
  }, [])

  useEffect(() => {
    void reload()
  }, [reload])

  const decide = async (requestId: string, approve: boolean) => {
    setBusy(true)
    setError('')
    const result = await decideDeviceRequest(requestId, approve, reason)
    setBusy(false)
    if (!result.ok) {
      setError(result.error ?? 'مقدرناش نسجل القرار.')
      return
    }
    setConfirming(null)
    setRefusing(null)
    setReason('')
    await reload()
  }

  const pending = requests.filter((row) => row.state === 'pending')
  const history = requests.filter((row) => row.state !== 'pending')

  return (
    <Card>
      <CardHead title="طلبات نقل الأجهزة" tag={`${pending.length} مستني`} />
      <p className="muted small">
        التطبيق بيتنصّب على جهاز واحد. لو بقى شغال على جهاز تاني، الجهاز الجديد بيشتغل محليًا بس وما يرفعش حاجة وما
        يظهرش في اللوحة، لحد ما تقرر هنا.
      </p>

      {error ? <div className="notice warn">{error}</div> : null}

      {!loaded ? <p className="muted">جارٍ التحميل…</p> : null}

      {loaded && !pending.length ? <Empty text="مفيش طلبات مستنية." /> : null}

      {pending.map((row) => (
        <div className="devrow" key={row.id}>
          <div className="cl-top">
            <b>{row.branch_name}</b>
            <span className="pill off">مستني قرار</span>
          </div>
          <div className="cl-mid">
            <span>{row.shop_name}</span>
            <span>{row.branch_code}</span>
          </div>
          <div className="devmachines">
            <div>
              <span className="devlabel">الجهاز المتنصّب عليه</span>
              <code>{row.from_machine_id ?? '—'}</code>
            </div>
            <div>
              <span className="devlabel">الجهاز اللي شغال عليه دلوقتي</span>
              <code>{row.to_machine_id}</code>
              {row.to_machine_label ? <span className="devhint">{row.to_machine_label}</span> : null}
            </div>
            <div>
              <span className="devlabel">وقت الطلب</span>
              <span>{stamp(row.requested_at)}</span>
            </div>
          </div>

          {confirming === row.id ? (
            <div className="notice warn">
              الموافقة تسليم، مش تصليح: الفرع «{row.branch_name}» بيقف خلاص على الجهاز ده، ومابقاش يستقبل رفع ولا
              يظهر في اللوحة كفرع شغال. التطبيق على الجهاز ده هيمسح بياناته ويبدأ من الأول كمتجر جديد بحساب مالك جديد،
              ومفيش حاجة بتتنقل معاه: لا الفرع ولا مفتاح الرفع ولا تسجيل الدخول. تاريخ الفرع الحالي هيفضل مقروء هنا.
              <div className="rowline" style={{ marginTop: 8 }}>
                <button type="button" className="secondarybtn" disabled={busy} onClick={() => void decide(row.id, true)}>
                  {busy ? 'لحظة…' : 'أيوه، سلّم الفرع'}
                </button>
                <button type="button" className="linkbtn" onClick={() => setConfirming(null)}>
                  إلغاء
                </button>
              </div>
            </div>
          ) : null}

          {refusing === row.id ? (
            <div className="notice info">
              الرفض بيسيب كل حاجة زي ما هي: الفرع بيفضل على جهازه الحالي، والجهاز الجديد يفضل شغال محليًا وبس.
              <label className="field">
                سبب الرفض
                <input
                  value={reason}
                  onChange={(event) => setReason(event.target.value.slice(0, 200))}
                  placeholder="مثال: الجهاز مش بتاع الفرع"
                />
              </label>
              <div className="rowline">
                <button type="button" className="secondarybtn" disabled={busy} onClick={() => void decide(row.id, false)}>
                  {busy ? 'لحظة…' : 'ارفض الطلب'}
                </button>
                <button
                  type="button"
                  className="linkbtn"
                  onClick={() => {
                    setRefusing(null)
                    setReason('')
                  }}
                >
                  إلغاء
                </button>
              </div>
            </div>
          ) : null}

          {confirming !== row.id && refusing !== row.id ? (
            <div className="cl-foot">
              <button type="button" className="secondarybtn" onClick={() => setConfirming(row.id)}>
                موافقة (تسليم الفرع)
              </button>
              <button type="button" className="secondarybtn" onClick={() => setRefusing(row.id)}>
                رفض
              </button>
            </div>
          ) : null}
        </div>
      ))}

      {history.length ? (
        <>
          <div className="divider">طلبات اتقررت</div>
          <div className="codelist">
            {history.map((row) => (
              <div className="coderow" key={row.id}>
                <div className="cl-top">
                  <b>{row.branch_name}</b>
                  <span className={`pill ${row.state === 'approved' ? 'on' : 'off'}`}>
                    {STATE_LABEL[row.state] ?? row.state}
                  </span>
                </div>
                <div className="cl-mid">
                  <span>{row.from_machine_id ?? '—'}</span>
                  <span>← {row.to_machine_id}</span>
                </div>
                <div className="cl-foot">
                  <span>اتقرر {stamp(row.decided_at)}</span>
                  <span>{row.decided_by_email ?? '—'}</span>
                </div>
                {row.refuse_reason ? <p className="muted small">السبب: {row.refuse_reason}</p> : null}
              </div>
            ))}
          </div>
        </>
      ) : null}

      {devices.length ? (
        <>
          <div className="divider">أجهزة الفروع</div>
          <div className="codelist">
            {devices.map((row) => (
              <div className="coderow" key={row.branch_id}>
                <div className="cl-top">
                  <b>{row.branch_name}</b>
                  <span className={`pill ${row.handed_over_at ? 'off' : row.approved_machine_id ? 'on' : 'off'}`}>
                    {row.handed_over_at
                      ? 'اتسلّم لجهاز تاني'
                      : row.approved_machine_id
                        ? 'مربوط بجهاز'
                        : 'لسه ما اتربطش'}
                  </span>
                </div>
                <div className="cl-mid">
                  <span>{row.shop_name}</span>
                  <span>{row.branch_code}</span>
                </div>
                <div className="cl-foot">
                  <span dir="ltr">{row.approved_machine_id ?? '—'}</span>
                  <span>
                    {row.handed_over_at
                      ? `اتسلّم ${stamp(row.handed_over_at)}`
                      : row.last_seen_at
                        ? `آخر رفع ${stamp(row.last_seen_at)}`
                        : 'عمره ما رفع'}
                  </span>
                </div>
              </div>
            ))}
          </div>
        </>
      ) : null}
    </Card>
  )
}
