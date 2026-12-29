import { useState } from 'react'
import { dayTotals, mergeReturns } from '../lib/aggregate'
import { formatAmount, formatMoney, timeLabel } from '../lib/format'
import { Card, CardHead, CurrencySwitch, Empty, SumStrip } from '../components/ui'
import { OrderDetailSheet } from '../components/OrderDetailSheet'
import { ChevronLeftIcon } from '../components/icons'
import type { ReturnRecord } from '../data/types'
import type { ScreenProps } from './shared'

export function ReturnsScreen(props: ScreenProps) {
  const { days, currency } = props
  const totals = dayTotals(days)
  const returns = mergeReturns(days)
  const amount = returns.reduce((sum, record) => sum + record.amount, 0)
  const cancelled = returns.filter((record) => record.kind === 'cancel').length
  const refunded = returns.length - cancelled
  const share = totals.sales ? (amount / totals.sales) * 100 : 0
  // الأوردر الملغي بيفتح بتفاصيله اللي في جهاز المطعم. المرتجع مالوش أوردر، فمالوش فتح.
  const [openRecord, setOpenRecord] = useState<ReturnRecord | null>(null)

  return (
    <div className="stack">
      {props.showCurrencySwitch === false ? null : (
        <CurrencySwitch options={props.currencyOptions} value={currency} onChange={props.onCurrency} />
      )}

      <SumStrip
        label="إجمالي الملغي والمرتجع"
        value={days.length ? formatMoney(amount, currency) : 'مفيش بيانات'}
        barPercent={days.length ? share : 0}
        tone="low"
        foot={
          days.length
            ? `${formatAmount(returns.length)} حالة · ${Math.round(share)}% من مبيعات اليوم · ملغي ${cancelled} · مرتجع ${refunded}`
            : 'الفرع ما بعتش بيانات اليوم ده'
        }
      />

      <Card>
        <CardHead title="الحالات" tag={`${returns.length} حالة`} />
        {returns.length ? (
          returns.map((record) => (
            <ReturnRow key={record.id} record={record} currency={currency} onOpen={() => setOpenRecord(record)} />
          ))
        ) : props.loadingSections.days ? (
          <p className="muted loadingline">بنحمّل الحالات…</p>
        ) : (
          <Empty
            text={
              days.length
                ? 'مفيش إلغاءات أو مرتجعات في اليوم ده.'
                : 'الفرع ما بعتش بيانات اليوم ده لسه، فمفيش حالات نعرضها.'
            }
          />
        )}
        {cancelled ? <div className="hint">دوس على أي أوردر ملغي تشوف تفاصيله كاملة من جهاز المطعم.</div> : null}
      </Card>

      {openRecord ? (
        <OrderDetailSheet
          record={openRecord}
          branchName={days.find((day) => day.branchId === openRecord.branchId)?.branchName ?? ''}
          currency={currency}
          onClose={() => setOpenRecord(null)}
        />
      ) : null}
    </div>
  )
}

function ReturnRow({
  record,
  currency,
  onOpen
}: {
  record: ReturnRecord
  currency: ScreenProps['currency']
  onOpen: () => void
}) {
  const body = (
    <>
      <div className="it">
        <div className="top">
          <span className="no">{record.reference}</span>
          <span className={`kind ${record.kind === 'cancel' ? 'cancel' : 'refund'}`}>
            {record.kind === 'cancel' ? 'ملغي' : 'مرتجع'}
          </span>
        </div>
        <div className="m">{record.reason}</div>
        <div className="by">
          {record.by ? `${record.by} · ` : ''}
          {timeLabel(record.at)}
        </div>
      </div>
      <div className="amt">
        {formatAmount(record.amount)}
        <span>{currency === 'EGP' ? 'ج.م' : 'ر.س'}</span>
      </div>
    </>
  )

  if (record.kind !== 'cancel') return <div className="rrow">{body}</div>

  return (
    <button type="button" className="rrow tappable" onClick={onOpen} aria-label={`تفاصيل الأوردر الملغي ${record.reference}`}>
      {body}
      <span className="rrow-go">
        <ChevronLeftIcon size={14} />
      </span>
    </button>
  )
}
