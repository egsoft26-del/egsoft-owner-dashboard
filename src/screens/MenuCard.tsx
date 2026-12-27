import { useEffect, useState } from 'react'
import { createPortal } from 'react-dom'
import { QRCodeSVG } from 'qrcode.react'
import { Card, CardHead, Empty } from '../components/ui'
import { listBranchMenus, regenerateMenuSlug, type BranchMenuRow } from '../lib/menu'

const when = (iso: string | null) =>
  iso
    ? new Date(iso).toLocaleString('ar-EG-u-nu-latn', {
        day: 'numeric',
        month: 'long',
        hour: 'numeric',
        minute: '2-digit'
      })
    : '—'

/**
 * منيو الفرع على النت: كل فرع ليه رابط قصير وكود QR.
 * المالك بيقدر ينسخ الرابط، يطبعه على ورقة للطربيزة، أو يغيّر الرابط لو اتسرب.
 */
export function MenuCard() {
  const [rows, setRows] = useState<BranchMenuRow[]>([])
  const [loaded, setLoaded] = useState(false)
  const [error, setError] = useState('')
  const [copied, setCopied] = useState<string | null>(null)
  const [confirming, setConfirming] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const [printing, setPrinting] = useState<BranchMenuRow | null>(null)

  const reload = async () => {
    const result = await listBranchMenus()
    setRows(result.rows)
    setError(result.error ?? '')
    setLoaded(true)
  }

  useEffect(() => {
    void reload()
  }, [])

  // الطباعة: بنستنى الورقة تترسم، بعدها بنفتح حوار الطباعة
  useEffect(() => {
    if (!printing) return
    const timer = window.setTimeout(() => {
      window.print()
      setPrinting(null)
    }, 250)
    return () => window.clearTimeout(timer)
  }, [printing])

  const copy = async (row: BranchMenuRow) => {
    try {
      await navigator.clipboard.writeText(row.menu_url)
      setCopied(row.id)
      window.setTimeout(() => setCopied((current) => (current === row.id ? null : current)), 2500)
    } catch {
      setError('النسخ مش متاح في المتصفح ده. اختار الرابط وانسخه بإيدك.')
    }
  }

  const regenerate = async (row: BranchMenuRow) => {
    setBusy(true)
    setError('')
    const result = await regenerateMenuSlug(row.id)
    setBusy(false)
    setConfirming(null)
    if (!result.ok) {
      setError(result.error ?? 'مقدرناش نغيّر الرابط.')
      return
    }
    await reload()
  }

  return (
    <Card>
      <CardHead title="منيو الفرع على النت" tag={`${rows.length} فرع`} />
      <p className="muted small">
        المنيو اللي بتحفظه في تطبيق الفرع بيظهر لوحده على صفحة عامة، والزائر بيفتحها من كود QR. الصفحة دي بتعرض
        الأصناف والأسعار بس، مفيش أي حاجة عن التكلفة أو المخزون.
      </p>

      {error ? <div className="notice warn">{error}</div> : null}

      {!loaded ? (
        <p className="muted">جارٍ التحميل…</p>
      ) : rows.length ? (
        <div className="codelist">
          {rows.map((row) => (
            <div className="coderow" key={row.id}>
              <div className="cl-top">
                <b>{row.name}</b>
                <span className={`pill ${row.is_published ? 'on' : 'off'}`}>
                  {row.is_published ? 'المنيو منشور' : 'لسه ما اترفعش'}
                </span>
              </div>

              {row.is_published ? (
                <>
                  <div className="cl-mid">
                    <span>{row.items_count} صنف</span>
                    <span>آخر تحديث {when(row.updated_at)}</span>
                  </div>

                  <div className="qrrow">
                    <div className="qrimg">
                      <QRCodeSVG value={row.menu_url} size={96} level="M" marginSize={2} />
                    </div>
                    <div className="qrside">
                      <span className="qrlabel">رابط المنيو</span>
                      <div className="menulink" dir="ltr">
                        {row.menu_url}
                      </div>
                      <div className="rowline">
                        <button type="button" className="secondarybtn" onClick={() => void copy(row)}>
                          {copied === row.id ? 'اتنسخ' : 'نسخ الرابط'}
                        </button>
                        <a className="secondarybtn" href={row.menu_url} target="_blank" rel="noreferrer">
                          فتح المنيو
                        </a>
                      </div>
                    </div>
                  </div>

                  <div className="cl-foot">
                    <button type="button" className="secondarybtn" onClick={() => setPrinting(row)}>
                      طباعة ورقة QR للطربيزة
                    </button>
                    <button
                      type="button"
                      className="secondarybtn"
                      onClick={() => setConfirming(confirming === row.id ? null : row.id)}
                    >
                      تغيير الرابط
                    </button>
                  </div>

                  {confirming === row.id ? (
                    <div className="notice warn">
                      لو غيّرت الرابط، كل كود مطبوع أو معلّق على الطربيزة هيبطّل يفتح المنيو، وهتحتاج تطبع واحد جديد.
                      <div className="rowline" style={{ marginTop: 8 }}>
                        <button
                          type="button"
                          className="secondarybtn"
                          disabled={busy}
                          onClick={() => void regenerate(row)}
                        >
                          {busy ? 'لحظة…' : 'أيوه، غيّر الرابط'}
                        </button>
                        <button type="button" className="linkbtn" onClick={() => setConfirming(null)}>
                          إلغاء
                        </button>
                      </div>
                    </div>
                  ) : null}
                </>
              ) : (
                <p className="muted small">
                  افتح تطبيق الفرع، احفظ المنيو مرة واحدة، وبعدها الرابط والكود بيشتغلوا هنا.
                </p>
              )}
            </div>
          ))}
        </div>
      ) : (
        <Empty text="لسه مفيش فروع على حسابك." />
      )}

      {printing ? createPortal(<MenuPrintSheet row={printing} />, document.body) : null}
    </Card>
  )
}

/** ورقة QR للطربيزة: صفحة واحدة، الكود كبير، واسم الفرع فوقه. */
export function MenuPrintSheet({ row }: { row: BranchMenuRow }) {
  return (
    <div className="printarea">
      <div className="prints">
        <div className="print-name">{row.name}</div>
        <div className="print-qr">
          <QRCodeSVG value={row.menu_url} size={520} level="M" marginSize={2} />
        </div>
        <div className="print-line">امسح الكود تشوف المنيو</div>
        <div className="print-url">{row.menu_url}</div>
      </div>
    </div>
  )
}
