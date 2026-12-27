import { useMemo, useState } from 'react'
import { Card, CardHead, Empty } from '../components/ui'
import { useComplaintInbox } from '../hooks/useComplaints'
import { REASON_LABELS, RATING_LABELS } from '../lib/complaints'
import { RatingFace } from '../components/RatingFace'
import { localDayKey, shortDayLabel, timeLabel } from '../lib/format'

/** وقت الشكوى: النهاردة بالساعة، وقبل كده باليوم والساعة. */
function whenLabel(iso: string): string {
  const date = new Date(iso)
  if (Number.isNaN(date.getTime())) return ''
  const day = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Africa/Cairo',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit'
  }).format(date)
  return day === localDayKey() ? `النهاردة · ${timeLabel(iso)}` : `${shortDayLabel(day)} · ${timeLabel(iso)}`
}

/**
 * شكاوى العملاء في لوحة المالك.
 * الشكوى اللي لسه ما اتقريتش بتبان زي رسالة جديدة: خط جانبي وأسم غامق ونقطة،
 * وأول ما المالك يفتحها بتتحول لمقروءة وترجع شكل عادي.
 */
export function ComplaintsScreen() {
  const { rows, unread, loading, error, markRead } = useComplaintInbox()
  const [onlyUnread, setOnlyUnread] = useState(false)
  const [openId, setOpenId] = useState<string | null>(null)

  const visible = useMemo(
    () => (onlyUnread ? rows.filter((row) => !row.read_at) : rows),
    [rows, onlyUnread]
  )

  const open = (id: string) => {
    setOpenId((current) => (current === id ? null : id))
    void markRead(id)
  }

  return (
    <div className="stack">
      <Card>
        <CardHead title="شكاوى العملاء" tag={unread ? `${unread} غير مقروءة` : `${rows.length} شكوى`} />

        <div className="inbox-tabs" role="group" aria-label="تصفية الشكاوى">
          <button
            type="button"
            className={`inbox-tab ${onlyUnread ? '' : 'on'}`}
            onClick={() => setOnlyUnread(false)}
          >
            الكل
          </button>
          <button
            type="button"
            className={`inbox-tab ${onlyUnread ? 'on' : ''}`}
            onClick={() => setOnlyUnread(true)}
          >
            غير مقروءة{unread ? ` (${unread})` : ''}
          </button>
        </div>

        {error ? <div className="notice warn">{error}</div> : null}
        {loading && !rows.length ? <p className="muted">جارٍ تحميل الشكاوى…</p> : null}

        {!loading && !visible.length ? (
          <Empty
            text={
              onlyUnread
                ? 'مفيش شكاوى جديدة. كل اللي وصل اتقري.'
                : 'مفيش شكاوى لسه. أول ما عميل يبعت شكوى من الكود اللي على الفاتورة هتظهر هنا.'
            }
          />
        ) : null}

        {visible.map((row) => {
          const isUnread = !row.read_at
          const isOpen = openId === row.id
          return (
            <button
              type="button"
              key={row.id}
              className={`inbox-row ${isUnread ? 'unread' : ''} ${isOpen ? 'open' : ''}`}
              onClick={() => open(row.id)}
              aria-expanded={isOpen}
            >
              <span className="inbox-mark" aria-hidden="true" />
              <div className="inbox-main">
                <div className="inbox-top">
                  <b className="inbox-branch">{row.branch_name || 'الفرع'}</b>
                  <span className="inbox-time">{whenLabel(row.created_at)}</span>
                </div>

                <div className="inbox-meta">
                  {row.rating ? (
                    <span className="inbox-rating">
                      <RatingFace value={row.rating} size={14} />
                      {RATING_LABELS[row.rating]}
                    </span>
                  ) : null}
                  {row.reason ? <span className="inbox-reason">{REASON_LABELS[row.reason] ?? row.reason}</span> : null}
                  {isUnread ? <span className="inbox-new">جديدة</span> : null}
                </div>

                {row.body ? (
                  <p className={`inbox-body ${isOpen ? 'full' : ''}`}>{row.body}</p>
                ) : (
                  <p className="inbox-body empty">من غير كلام، تقييم بس.</p>
                )}

                {isOpen && row.phone ? <span className="inbox-phone">رقم العميل: {row.phone}</span> : null}
                {isOpen && !isUnread ? <span className="inbox-read">اتقريت</span> : null}
              </div>
            </button>
          )
        })}
      </Card>

      <p className="muted small">
        الشكاوى بتيجي من الكود اللي على الفاتورة. العميل بيفتح الصفحة ويبعت من غير تسجيل، والشكوى بتوصل هنا وفي
        تطبيق الكاشير على طول.
      </p>
    </div>
  )
}
