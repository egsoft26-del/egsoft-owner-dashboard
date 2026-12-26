import { dayTotals, mergeExpenses, mergeReturns } from '../lib/aggregate'
import { CURRENCY_SYMBOL, formatAmount, formatMoney } from '../lib/format'
import { Card, CardHead, MoreRow } from '../components/ui'
import { AlertIcon, BagIcon, BoxIcon, WalletIcon } from '../components/icons'
import type { Branch } from '../data/types'
import type { Route } from '../components/ui'
import type { ScreenProps } from './shared'

interface MoreProps extends ScreenProps {
  onNavigate: (route: Route) => void
  alertCount: number
  sourceLabel: string
  sourceNote: string
  branches: Branch[]
  onSignOut?: () => void
}

export function MoreScreen(props: MoreProps) {
  const totals = dayTotals(props.days)
  const returns = mergeReturns(props.days)
  const expenses = mergeExpenses(props.days).reduce((sum, line) => sum + line.amount, 0)
  const lowStock = props.inventory.filter(
    (row) => row.currency === props.currency && row.quantity < row.reorderLevel
  ).length

  return (
    <div className="stack">
      <Card>
        <MoreRow
          icon={<AlertIcon size={16} />}
          label="التنبيهات"
          value={`${props.alertCount} تنبيه`}
          onClick={() => props.onNavigate('alerts')}
        />
        <MoreRow
          icon={<WalletIcon size={16} />}
          label="المصروفات"
          value={formatMoney(expenses, props.currency)}
          onClick={() => props.onNavigate('expenses')}
        />
        <MoreRow
          icon={<BagIcon size={16} />}
          label="المرتجعات والإلغاءات"
          value={`${formatAmount(returns.length)} حالة · ${formatMoney(
            returns.reduce((sum, record) => sum + record.amount, 0),
            props.currency
          )}`}
          onClick={() => props.onNavigate('returns')}
        />
        <MoreRow
          icon={<BoxIcon size={16} />}
          label="المخزن"
          value={`${lowStock} صنف تحت حد الطلب`}
          onClick={() => props.onNavigate('inventory')}
        />
      </Card>

      <Card>
        <CardHead title="الفروع" tag={`${props.branches.length} فرع`} />
        {props.branches.map((branch) => (
          <div className="branchrow" key={branch.id}>
            <div className="br-name">
              {branch.name}
              <span className="br-city">{branch.city}</span>
            </div>
            <div className="br-fig">
              <b>{CURRENCY_SYMBOL[branch.currency]}</b>
              <span>{branch.isOpen ? 'مفتوح' : 'مقفول'}</span>
            </div>
          </div>
        ))}
        <p className="muted small">
          الفروع جاية من البيانات نفسها، فأي فرع جديد يضاف في المصدر يظهر هنا من غير أي تعديل في الموقع.
        </p>
      </Card>

      {props.onSignOut ? (
        <Card>
          <MoreRow
            icon={<AlertIcon size={16} />}
            label="تسجيل الخروج"
            value="إنهاء الجلسة على الجهاز ده"
            onClick={props.onSignOut}
          />
        </Card>
      ) : null}

      <Card>
        <CardHead title="مصدر البيانات" tag={props.sourceLabel} />
        <p className="muted">{props.sourceNote}</p>
        <div className="kv">
          <span>مبيعات اليوم المختار</span>
          <b>{formatMoney(totals.sales, props.currency)}</b>
        </div>
        <div className="kv">
          <span>مصروفات اليوم المختار</span>
          <b>{formatMoney(expenses, props.currency)}</b>
        </div>
      </Card>
    </div>
  )
}
