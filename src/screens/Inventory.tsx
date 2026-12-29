import { formatAmount } from '../lib/format'
import { Card, CardHead, Empty } from '../components/ui'
import type { ScreenProps } from './shared'

export function InventoryScreen(props: ScreenProps) {
  const rows = props.inventory.filter((row) => row.currency === props.currency)
  const low = rows
    .filter((row) => row.quantity < row.reorderLevel)
    .sort((a, b) => a.quantity / a.reorderLevel - b.quantity / b.reorderLevel)

  return (
    <div className="stack">
      <Card>
        <CardHead title="نواقص" tag={`${low.length} صنف`} />
        {low.length ? (
          low.map((row) => (
            <div className="row inv low" key={row.id}>
              <div className="it">
                <div className="top">
                  <span className="n">{row.name}</span>
                  <span className="qty">
                    <b>{formatAmount(row.quantity, true)}</b>
                    <span>{row.unit}</span>
                  </span>
                </div>
                <div className="m">
                  حد الطلب {formatAmount(row.reorderLevel, true)} {row.unit} · ناقص{' '}
                  {formatAmount(row.reorderLevel - row.quantity, true)} {row.unit}
                  {props.allBranches ? ` · ${row.branchName}` : ''}
                </div>
              </div>
            </div>
          ))
        ) : (
          props.loadingSections.inventory ? (
            <p className="muted loadingline">بنحمّل المخزن…</p>
          ) : (
            <Empty text="كل الأصناف فوق حد إعادة الطلب." />
          )
        )}
      </Card>
    </div>
  )
}
