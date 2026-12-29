import { buildAlerts } from '../lib/alerts'
import { AlertRow, Card, CardHead, Empty } from '../components/ui'
import type { ScreenProps } from './shared'

export function AlertsScreen(props: ScreenProps) {
  const items = buildAlerts(props.days, props.ops, props.inventory, props.currency)

  return (
    <div className="stack">
      <Card>
        <CardHead title="التنبيهات" tag={`${items.length} تنبيه`} />
        {items.length ? (
          items.map((item, index) => (
            <AlertRow
              key={`${item.tone}-${index}-${item.title}`}
              tone={item.tone}
              title={item.title}
              detail={item.detail}
              meta={item.meta}
            />
          ))
        ) : props.loadingSections.days || props.loadingSections.ops || props.loadingSections.inventory ? (
          <p className="muted loadingline">بنحمّل التنبيهات…</p>
        ) : (
          <Empty
            text={
              props.days.length
                ? 'مفيش تنبيهات دلوقتي.'
                : 'مفيش بيانات وصلت من الفرع النهاردة، فمفيش تنبيهات نطلعها.'
            }
          />
        )}
      </Card>
    </div>
  )
}
