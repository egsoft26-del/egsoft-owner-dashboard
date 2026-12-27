import { useEffect, useMemo, useState, type FormEvent } from 'react'
import { createPortal } from 'react-dom'
import { QRCodeSVG } from 'qrcode.react'
import { Card, CardHead, Empty } from '../components/ui'
import { TablesPrintSheet } from '../components/PrintSheet'
import {
  createTable,
  listTables,
  regenerateTableToken,
  setTableActive,
  type DiningTableRow
} from '../lib/order'

/**
 * ترابيزات الطلب: كل ترابيزة ليها كود، والكود ده هو اللي في الـ QR على الترابيزة.
 * الكود مش مبني على رقم الترابيزة، فمحدش يقدر يخمّن ترابيزة تانية.
 */
export function TablesCard({ branches }: { branches: { id: string; name: string }[] }) {
  const [rows, setRows] = useState<DiningTableRow[]>([])
  const [loaded, setLoaded] = useState(false)
  const [error, setError] = useState('')
  const [branchId, setBranchId] = useState('')
  const [label, setLabel] = useState('')
  const [busy, setBusy] = useState(false)
  const [confirming, setConfirming] = useState<string | null>(null)
  const [printing, setPrinting] = useState<DiningTableRow[] | null>(null)

  const reload = async () => {
    const result = await listTables()
    setRows(result.rows)
    setError(result.error ?? '')
    setLoaded(true)
  }

  useEffect(() => {
    void reload()
  }, [])

  useEffect(() => {
    if (branchId || !branches.length) return
    setBranchId(branches[0].id)
  }, [branchId, branches])

  useEffect(() => {
    if (!printing) return
    const timer = window.setTimeout(() => {
      window.print()
      setPrinting(null)
    }, 250)
    return () => window.clearTimeout(timer)
  }, [printing])

  const grouped = useMemo(() => {
    const map = new Map<string, DiningTableRow[]>()
    for (const row of rows) {
      const list = map.get(row.branch_name) ?? []
      list.push(row)
      map.set(row.branch_name, list)
    }
    return [...map.entries()]
  }, [rows])

  const add = async (event: FormEvent) => {
    event.preventDefault()
    if (!branchId || !label.trim()) return
    setBusy(true)
    setError('')
    const result = await createTable(branchId, label.trim())
    setBusy(false)
    if (!result.ok) {
      setError(result.error ?? 'مقدرناش نضيف الترابيزة.')
      return
    }
    setLabel('')
    await reload()
  }

  const changeCode = async (row: DiningTableRow) => {
    setBusy(true)
    setError('')
    const result = await regenerateTableToken(row.id)
    setBusy(false)
    setConfirming(null)
    if (!result.ok) {
      setError(result.error ?? 'مقدرناش نغيّر الكود.')
      return
    }
    await reload()
  }

  const toggle = async (row: DiningTableRow) => {
    setBusy(true)
    setError('')
    const result = await setTableActive(row.id, !row.is_active)
    setBusy(false)
    if (!result.ok) {
      setError(result.error ?? 'مقدرناش نغيّر حالة الترابيزة.')
      return
    }
    await reload()
  }

  return (
    <Card>
      <CardHead title="ترابيزات الطلب بالكود" tag={`${rows.length} ترابيزة`} />
      <p className="muted small">
        كل ترابيزة ليها كود خاص بيها. الزبون بيمسح الكود فيشوف المنيو ويبعت طلبه، والكاشير في التطبيق بيقبل الطلب أو
        يرفضه. الطلب ما بيتحسبش بيعة غير لما الكاشير يقبله.
      </p>

      {error ? <div className="notice warn">{error}</div> : null}

      {rows.length ? (
        <button type="button" className="secondarybtn widebtn" onClick={() => setPrinting(rows)}>
          طباعة ورقة كل الترابيزات ({rows.length})
        </button>
      ) : null}

      <form onSubmit={add}>
        <label className="field">
          الفرع
          <select value={branchId} onChange={(event) => setBranchId(event.target.value)}>
            {branches.map((branch) => (
              <option key={branch.id} value={branch.id}>
                {branch.name}
              </option>
            ))}
          </select>
        </label>
        <label className="field">
          اسم الترابيزة
          <input
            value={label}
            onChange={(event) => setLabel(event.target.value)}
            placeholder="ترابيزة 5"
            maxLength={40}
          />
        </label>
        <button className="primary-btn" type="submit" disabled={busy || !label.trim() || !branchId}>
          {busy ? 'لحظة…' : 'إضافة ترابيزة'}
        </button>
      </form>

      {!loaded ? (
        <p className="muted">جارٍ التحميل…</p>
      ) : grouped.length ? (
        grouped.map(([branchName, list]) => (
          <div key={branchName} className="codelist">
            <div className="tbl-branch">
              <span>{branchName}</span>
              <button type="button" className="linkbtn" onClick={() => setPrinting(list)}>
                طباعة ترابيزات الفرع
              </button>
            </div>
            {list.map((row) => (
              <div className="coderow" key={row.id}>
                <div className="cl-top">
                  <b>{row.label}</b>
                  <span className={`pill ${row.is_active ? 'on' : 'off'}`}>
                    {row.is_active ? 'شغالة' : 'مقفولة'}
                  </span>
                </div>

                <div className="qrrow">
                  <div className="qrimg">
                    <QRCodeSVG value={row.table_url} size={84} level="M" marginSize={2} />
                  </div>
                  <div className="qrside">
                    <span className="qrlabel">كود الترابيزة</span>
                    <div className="menulink" dir="ltr">
                      {row.table_url}
                    </div>
                    <div className="rowline">
                      <button
                        type="button"
                        className="secondarybtn"
                        onClick={() => setConfirming(confirming === row.id ? null : row.id)}
                      >
                        تغيير الكود
                      </button>
                      <button type="button" className="secondarybtn" disabled={busy} onClick={() => void toggle(row)}>
                        {row.is_active ? 'إيقاف' : 'تشغيل'}
                      </button>
                    </div>
                  </div>
                </div>

                {confirming === row.id ? (
                  <div className="notice warn">
                    لو غيّرت الكود، الكود المطبوع على الترابيزة دي هيبطّل يشتغل، وهتحتاج تطبع واحد جديد وتحطه مكانه.
                    <div className="rowline" style={{ marginTop: 8 }}>
                      <button type="button" className="secondarybtn" disabled={busy} onClick={() => void changeCode(row)}>
                        {busy ? 'لحظة…' : 'أيوه، غيّر الكود'}
                      </button>
                      <button type="button" className="linkbtn" onClick={() => setConfirming(null)}>
                        إلغاء
                      </button>
                    </div>
                  </div>
                ) : null}
              </div>
            ))}
          </div>
        ))
      ) : (
        <Empty text="لسه مفيش ترابيزات. ضيف أول ترابيزة من فوق." />
      )}

      {printing
        ? createPortal(
            <TablesPrintSheet
              cells={printing.map((row) => ({
                label: row.label,
                value: row.table_url,
                note: row.branch_name
              }))}
            />,
            document.body
          )
        : null}
    </Card>
  )
}
