import { useState, type FormEvent } from 'react'
import { CloseIcon, PlusIcon } from './icons'
import { linkBranchFromSession } from '../lib/ownerAuth'
import { invalidateTokenBranches } from '../data/supabase/tokenSource'
import { readSession } from '../lib/session'

/**
 * «إضافة فرع» من شريط الفروع: خانتين، كود المطعم وكود الفرع.
 * كود المطعم بيعرّف المطعم، وكود الفرع بيعرّف الفرع الواحد تحته، والاتنين
 * مطلوبين — مفيش خانة واحدة بتخمّن. الفرع بيتضاف على الحساب ويظهر في الشريط
 * على طول بعد التحديث (dashboard_link_branch).
 */
export function AddBranchSheet({ onClose }: { onClose: () => void }) {
  const [shopCode, setShopCode] = useState('')
  const [branchCode, setBranchCode] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [done, setDone] = useState<{ shop: string; branch: string; branches: number } | null>(null)

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    const session = readSession()
    if (!session) return
    setBusy(true)
    setError('')
    const result = await linkBranchFromSession(session.token, shopCode, branchCode)
    setBusy(false)
    if (!result.ok) {
      setError(result.error || 'مقدرناش نضيف الفرع بالكودين دول.')
      return
    }
    invalidateTokenBranches()
    setDone({
      shop: result.shop_name ?? '',
      branch: result.branch?.name ?? branchCode.trim().toUpperCase(),
      branches: (result.branches ?? []).length
    })
  }

  return (
    <div className="sheet-backdrop" role="dialog" aria-modal="true" aria-label="إضافة فرع" onClick={onClose}>
      <div className="sheet" onClick={(event) => event.stopPropagation()}>
        <div className="sheet-head">
          <h3>إضافة فرع</h3>
          <button type="button" className="iconbtn" onClick={onClose} aria-label="إغلاق">
            <CloseIcon />
          </button>
        </div>

        {done ? (
          <div className="sheet-body">
            <div className="notice ok">
              «{done.branch}» اتضاف على حسابك{done.shop ? ` تحت «${done.shop}»` : ''}
            </div>
            <p className="muted small">
              الفروع اللي على الحساب دلوقتي: {done.branches}. لو الفرع لسه ما اشتغلش على جهازه، سطّبه بكود المطعم
              ده الأول.
            </p>
            <button className="primary-btn" type="button" onClick={() => window.location.reload()}>
              تمام، حدّث الصفحة
            </button>
          </div>
        ) : (
          <div className="sheet-body">
          <form className="loginform" onSubmit={submit}>
            <p className="muted">
              كود المطعم بيعرّف المطعم، وكود الفرع بيعرّف الفرع الواحد اللي عايز تضيفه. الاتنين مطلوبين.
            </p>
            <label className="field">
              كود المطعم
              <input
                value={shopCode}
                onChange={(event) => setShopCode(event.target.value)}
                autoComplete="off"
                dir="ltr"
                spellCheck={false}
                placeholder="A3F9C21B7D"
                required
              />
            </label>
            <label className="field">
              كود الفرع
              <input
                value={branchCode}
                onChange={(event) => setBranchCode(event.target.value)}
                autoComplete="off"
                dir="ltr"
                spellCheck={false}
                placeholder="BR-XXXX0000"
                required
              />
            </label>
            {error ? <div className="notice warn">{error}</div> : null}
            <button className="primary-btn" type="submit" disabled={busy || !shopCode.trim() || !branchCode.trim()}>
              <PlusIcon size={15} />
              {busy ? 'لحظة…' : 'اربط الفرع'}
            </button>
          </form>
          </div>
        )}
      </div>
    </div>
  )
}
