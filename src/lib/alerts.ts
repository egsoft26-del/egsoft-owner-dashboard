import type { BranchDay, BranchOps, CurrencyCode, InventoryRow } from '../data/types'
import { formatAmount, formatMoney } from '../lib/format'

export interface AlertItem {
  tone: 'stock' | 'cash' | 'order' | 'staff'
  title: string
  detail: string
  meta: string
}

/** التنبيهات مشتقة من نفس البيانات المعروضة، مش قايمة ثابتة. */
export function buildAlerts(
  days: BranchDay[],
  ops: BranchOps[],
  inventory: InventoryRow[],
  currency: CurrencyCode
): AlertItem[] {
  const items: AlertItem[] = []

  for (const branch of ops.filter((row) => row.currency === currency)) {
    if (branch.drawer) {
      const difference = branch.drawer.counted - branch.drawer.expected
      if (difference !== 0) {
        items.push({
          tone: 'cash',
          title: `فرق في درج ${branch.branchName}`,
          detail: `${difference < 0 ? 'أقل' : 'أكثر'} بـ ${formatMoney(Math.abs(difference), currency)} عن المتوقع`,
          meta: 'كاشير · اليوم'
        })
      }
    }
    for (const shift of branch.staff.filter((row) => row.lateMinutes > 0)) {
      items.push({
        tone: 'staff',
        title: `تأخير حضور · ${shift.name}`,
        detail: `متأخر ${shift.lateMinutes} دقيقة · ${branch.branchName}`,
        meta: 'حضور · اليوم'
      })
    }
  }

  for (const row of inventory.filter((item) => item.currency === currency && item.quantity < item.reorderLevel)) {
    items.push({
      tone: 'stock',
      title: `${row.name} تحت حد الطلب`,
      detail: `باقي ${formatAmount(row.quantity, true)} ${row.unit} · الحد ${formatAmount(row.reorderLevel, true)} ${row.unit}`,
      meta: `مخزون · ${row.branchName}`
    })
  }

  for (const day of days) {
    if (day.cancelledOrders > 0) {
      items.push({
        tone: 'order',
        title: `${formatAmount(day.cancelledOrders)} طلب ملغي · ${day.branchName}`,
        detail: `بقيمة ${formatMoney(day.cancelledAmount, currency)}`,
        meta: 'طلبات · اليوم المختار'
      })
    }
  }

  return items
}
