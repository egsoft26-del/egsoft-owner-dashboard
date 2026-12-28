import { useState } from 'react'
import { CloseIcon, TrashIcon } from './icons'
import { removeBranchFromSession } from '../lib/ownerAuth'
import { invalidateTokenBranches } from '../data/supabase/tokenSource'
import { readSession } from '../lib/session'
import { durationLabel, timeLabel } from '../lib/format'
import { removalDoneNote, removalInfo, removalNote } from '../lib/branchRemovalCore'
import type { Branch } from '../data/types'

export interface RemovedBranch {
  name: string
  deviceLive: boolean
  branches: number
}

/**
 * «إزالة فرع» من شريط الفروع.
 *
 * لو المالك واقف على فرع واحد، الشاشة بتفتح على تأكيد الفرع ده بنفسه. لو
 * واقف على «كل الفروع»، بتعرض الفروع الأول وهو يختار. التأكيد بيسمّي الفرع
 * وبيكتب حالة جهازه (شغال ولا بطل يرفع) قبل أي حاجة تتشال.
 *
 * الإزالة مش مسح: الفرع بيختفي من الحساب، وبياناته تفضل في القاعدة، ويرجع
 * بكود المطعم وكود الفرع.
 */
export function RemoveBranchSheet({
  branches,
  currentId,
  onClose,
  onRemoved
}: {
  branches: Branch[]
  currentId: string
  onClose: () => void
  onRemoved: (result: RemovedBranch) => void
}) {
  const current = branches.find((branch) => branch.id === currentId) ?? null
  const [target, setTarget] = useState<Branch | null>(current)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [done, setDone] = useState<RemovedBranch | null>(null)

  const remove = async () => {
    const session = readSession()
    if (!session || !target) return
    setBusy(true)
    setError('')
    const result = await removeBranchFromSession(session.token, target.id)
    setBusy(false)
    if (!result.ok) {
      setError(result.error || 'مقدرناش نشيل الفرع. جرّب تاني.')
      return
    }
    invalidateTokenBranches()
    const outcome: RemovedBranch = {
      name: result.branch_name || target.name,
      deviceLive: Boolean(result.device_live),
      branches: result.branches ?? 0
    }
    setDone(outcome)
    onRemoved(outcome)
  }

  const info = target ? removalInfo(target.lastSeenAt) : null
  const note = info
    ? removalNote(info.state, info.minutes === null ? '' : durationLabel(info.minutes))
    : ''

  return (
    <div className="sheet-backdrop" role="dialog" aria-modal="true" aria-label="إزالة فرع" onClick={onClose}>
      <div className="sheet" onClick={(event) => event.stopPropagation()}>
        <div className="sheet-head">
          <h3>إزالة فرع</h3>
          <button type="button" className="iconbtn" onClick={onClose} aria-label="إغلاق">
            <CloseIcon />
          </button>
        </div>

        {done ? (
          <div className="sheet-body">
            <div className="notice ok">{removalDoneNote(done.name, done.deviceLive)}</div>
            <p className="muted small">
              الفروع اللي على حسابك دلوقتي: {done.branches}. لو شلت آخر فرع، تقدر تضيف فرع بكود المطعم وكود الفرع
              من «إضافة فرع».
            </p>
            <button className="primary-btn" type="button" onClick={onClose}>
              تمام
            </button>
          </div>
        ) : target ? (
          <div className="sheet-body">
            <div className="removetarget">
              <span className="k">هتشيل الفرع</span>
              <b>{target.name}</b>
              {target.city ? <span className="muted small">كود {target.city}</span> : null}
            </div>
            <div className={`notice ${info?.state === 'live' ? 'warn' : 'info'}`}>{note}</div>
            <p className="muted small">
              مفيش مبيعات بتتمسح من حسابك. الفرع يقدر يرجع تاني بكود المطعم وكود الفرع.
            </p>
            {error ? <div className="notice warn">{error}</div> : null}
            <div className="rowline">
              <button className="danger-btn" type="button" disabled={busy} onClick={remove}>
                <TrashIcon size={15} />
                {busy ? 'لحظة…' : 'إزالة الفرع من حسابي'}
              </button>
              <button className="secondarybtn" type="button" onClick={onClose} disabled={busy}>
                سيبها زي ما هي
              </button>
            </div>
            {current ? null : (
              <button className="linkbtn" type="button" onClick={() => setTarget(null)}>
                اختار فرع تاني
              </button>
            )}
          </div>
        ) : (
          <div className="sheet-body">
            <p className="muted">اختار الفرع اللي عايز تشيله من حسابك.</p>
            {branches.map((branch) => {
              const row = removalInfo(branch.lastSeenAt)
              return (
                <button key={branch.id} type="button" className="dayrow" onClick={() => setTarget(branch)}>
                  <b>{branch.name}</b>
                  <span className="muted small">
                    {row.state === 'never' ? 'لسه ما رفعش' : `آخر رفع ${timeLabel(branch.lastSeenAt as string)}`}
                  </span>
                </button>
              )
            })}
          </div>
        )}
      </div>
    </div>
  )
}
