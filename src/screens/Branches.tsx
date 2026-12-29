import { currencySymbol, formatAmount, formatMoney, timeLabel } from '../lib/format'
import type { Branch, BranchDay } from '../data/types'
import type { BranchHealth } from '../lib/health'

/**
 * كل فروع الحساب في مكان واحد: مبيعات اليوم المختار لكل فرع، وحالة الرفع.
 * الفروع هنا كلها، مش المفلترة على العملة المعروضة، عشان ما يختفيش فرع.
 */
export function BranchesSection({
  branches,
  days,
  health
}: {
  branches: Branch[]
  days: BranchDay[]
  health: BranchHealth[]
}) {
  if (!branches.length) {
    return <p className="muted">مفيش فروع على المتجر لسه. أول ما جهاز فرع يشتغل بكود المتجر هيظهر هنا لوحده.</p>
  }

  const stateOf = (id: string) => health.find((item) => item.branchId === id)
  // فرع واحد بس = الأرقام اللي فوق هي أرقامه بالظبط، فمش بنكرّرها في الكارت
  const solo = branches.length === 1

  return (
    <div className="branchgrid">
      {branches.map((branch) => {
        const day = days.find((row) => row.branchId === branch.id)
        const state = stateOf(branch.id)
        const tone = state?.state === 'live' ? 'on' : state?.state === 'stale' ? 'warn' : 'off'
        const lastSeen = branch.handedOverAt
          ? 'اتسلّم لجهاز تاني'
          : branch.lastSeenAt
            ? `آخر رفع ${timeLabel(branch.lastSeenAt)}`
            : 'لسه ما رفعش'
        return (
          <article className="branchcard" key={branch.id}>
            <header>
              <b>{branch.name}</b>
              <span className={`dot ${tone}`} aria-hidden="true" />
            </header>
            {solo ? null : !day ? (
              // الفرع ما رفعش لليوم المختار: بنقول كده، مش صفر
              <p className="muted small">الفرع ما بعتش بيانات اليوم المختار.</p>
            ) : (
              <div className="branchmoney">
                <div>
                  <span className="k">المسجّل</span>
                  <b>
                    {formatAmount(day.sales)} <span className="cur">{currencySymbol(branch.currency)}</span>
                  </b>
                </div>
                <div>
                  <span className="k">المحصّل</span>
                  <b>
                    {day.collected !== null ? formatAmount(day.collected) : '—'}{' '}
                    <span className="cur">{currencySymbol(branch.currency)}</span>
                  </b>
                </div>
              </div>
            )}
            <footer>
              {solo || !day ? null : <span>{formatAmount(day.orders)} طلب</span>}
              <span className={`lastseen ${tone}`}>{lastSeen}</span>
            </footer>
            {!solo && day && day.averageOrder ? (
              <p className="branchavg">متوسط الطلب {formatMoney(day.averageOrder, branch.currency, true)}</p>
            ) : null}
          </article>
        )
      })}
    </div>
  )
}
