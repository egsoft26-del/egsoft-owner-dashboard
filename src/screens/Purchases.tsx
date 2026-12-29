import { Card, CardHead, KeyValue } from '../components/ui'
import { formatAmount, formatMoney } from '../lib/format'
import type { ScreenProps } from './shared'

/**
 * المشتريات: مشتريات الخامات (اللي بتحرّك مخزن المحل) والمشتريات اللي مش خامات
 * (مصروف بس)، والإجمالي. عرض فقط — المشتريات ما بتتخصمش من المبيعات هنا.
 *
 * اليوم اللي مالوش صف مشتريات ما بيتعرضش كصفر: ممكن يكون اتشال بقاعدة المساحة
 * والاحتفاظ، أو الفرع ما رفعش مشترياته لسه. في الحالتين بنقول للحقيقة ونوجّه
 * للجهاز الرئيسي في المحل.
 */
export function PurchasesScreen(props: ScreenProps) {
  const { days, currency } = props
  const total = days.reduce(
    (sum, day) => ({
      raw: sum.raw + (day.purchases?.raw ?? 0),
      other: sum.other + (day.purchases?.other ?? 0),
      total: sum.total + (day.purchases?.total ?? 0),
      lines: sum.lines + (day.purchases?.lines ?? 0)
    }),
    { raw: 0, other: 0, total: 0, lines: 0 }
  )
  const missing = days.filter((day) => !day.purchases)
  const shown = days.filter((day) => Boolean(day.purchases))

  return (
    <div className="stack">
      <Card>
        <CardHead title="مشتريات اليوم" />
        {shown.length ? (
          <>
            <KeyValue label="مشتريات خامات" value={formatMoney(total.raw, currency)} />
            <KeyValue label="مشتريات غير خامات" value={formatMoney(total.other, currency)} />
            <KeyValue label="إجمالي المشتريات" value={formatMoney(total.total, currency)} />
            <KeyValue label="عدد بنود المشتريات" value={formatAmount(total.lines)} />
            <p className="muted">المشتريات للعرض بس، ومش بتتخصم من المبيعات.</p>
          </>
        ) : null}
      </Card>

      {missing.length ? (
        <Card>
          <CardHead title="بيانات مش متاحة" />
          <p>
            مشتريات {missing.length > 1 ? 'الفروع دي' : 'الفرع ده'} مش موجودة على الموقع: {missing.map((day) => day.branchName).join('، ')}.
          </p>
          <p className="muted">
            اليوم ممكن يكون اتشال من الموقع بقاعدة المساحة والاحتفاظ، أو الفرع لسه ما رفعش مشترياته. راجع الجهاز الرئيسي في المحل —
            البيانات الأصلية محفوظة عنده.
          </p>
        </Card>
      ) : null}
    </div>
  )
}
