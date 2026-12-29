import { formatMoney, shortDayLabel, timeLabel } from '../lib/format'
import { branchHealth } from '../lib/health'
import { Card, CardHead, Empty, KeyValue, StaffCard } from '../components/ui'
import type { ScreenProps } from './shared'

export function OpsScreen(props: ScreenProps) {
  const { currency, isToday, ops, calendarToday } = props
  const branches = ops.filter((branch) => branch.currency === currency)
  // بعد نص الليل الصفوف اللي في الإيد بتبقى بتاعة أمس، فبنستنى حضور اليوم الجديد
  const staffOf = (branch: (typeof branches)[number]) =>
    branch.calendarDate && branch.calendarDate !== calendarToday ? [] : branch.staff

  return (
    <div className="stack">
      <div className="notice info">
        الحضور بيتسجل بتاريخ اليوم الحقيقي، مش بتاريخ يوم التشغيل: يوم التشغيل ممكن يبقى قبل التاريخ أو بعده.
        الدرج والأرقام فوق بيتبعوا يوم التشغيل المختار. الحضور لليوم الحقيقي بس، ومفيش رجوع لأيام فاتت.
      </div>

      {!isToday ? (
        <div className="notice warn">انت بتقرأ يوم قديم، والحضور والدرج تحت لليوم الحالي.</div>
      ) : null}

      {branches.length ? (
        branches.map((branch) => {
          const drawer = branch.drawer
          const difference = drawer ? drawer.counted - drawer.expected : 0
          return (
            <div className="opsbranch" key={branch.branchId}>
              <Card>
                <div className="statuscard">
                  <div className="st">
                    <div className={`pulse ${branch.isOpen ? '' : 'off'}`} />
                    <div>
                      <div className="t">
                        {branch.branchName} · {branch.isOpen ? 'مفتوح' : 'مقفول'}
                      </div>
                      <div className="s">
                        فتح {branch.opensAt} · يقفل {branch.closesAt}
                      </div>
                      <div className="s">
                        {(() => {
                          const health = props.health.find((item) => item.branchId === branch.branchId)
                          if (!health || health.state === 'never') return 'آخر رفع: لسه ما وصلش'
                          return `آخر رفع: ${health.lastSeenAt ? timeLabel(health.lastSeenAt) : '—'}`
                        })()}
                      </div>
                    </div>
                  </div>
                  <div className={`switch ${branch.isOpen ? '' : 'off'}`} role="img" aria-label={branch.isOpen ? 'مفتوح' : 'مقفول'}>
                    <i />
                  </div>
                </div>
              </Card>

              <Card>
                <CardHead
                  title="درج الكاشير · يوم التشغيل"
                  tag={drawer ? (drawer.isClosed ? 'اتقفل' : 'مفتوح') : 'مفيش بيانات'}
                />
                {drawer ? (
                  <>
                    {drawer.openedAt ? <KeyValue label="اتفتح" value={timeLabel(drawer.openedAt)} /> : null}
                    <KeyValue label="المتوقع في الدرج" value={formatMoney(drawer.expected, currency)} />
                    <KeyValue label="المعدود فعليًا" value={formatMoney(drawer.counted, currency)} />
                    <KeyValue
                      label="الفرق"
                      value={
                        difference === 0
                          ? 'مطابق للمتوقع'
                          : difference < 0
                            ? `أقل بـ ${formatMoney(-difference, currency)}`
                            : `أكثر بـ ${formatMoney(difference, currency)}`
                      }
                      tone={difference === 0 ? 'pos' : difference < 0 ? 'neg' : 'pos'}
                    />
                  </>
                ) : (
                  <Empty text="الفرع ما بعتش بيانات الدرج النهاردة. الدرج بيتعرض لما تطبيق الفرع يبعت فتحه وقفله." />
                )}
              </Card>

              <div className="span2">
                <StaffCard
                  shifts={staffOf(branch)}
                  branchName={branch.branchName}
                  dateLabel={shortDayLabel(calendarToday)}
                />
              </div>
            </div>
          )
        })
      ) : (
        <Card>
          props.loadingSections.ops ? (
            <p className="muted loadingline">بنحمّل التشغيل…</p>
          ) : (
            <Empty text="مفيش فروع بالعملة دي." />
          )
        </Card>
      )}
    </div>
  )
}
