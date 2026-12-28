import type { BranchDay, BranchOps, CurrencyCode, InventoryRow, TrendPoint } from '../data/types'
import type { BranchHealth } from '../lib/health'

export interface CurrencyOption {
  currency: CurrencyCode
  amount: number
  branches: number
}

export interface ScreenProps {
  date: string
  isToday: boolean
  allBranches: boolean
  branchLabel: string
  /** فروع اليوم المختار، بعد الفلترة على العملة المعروضة */
  days: BranchDay[]
  currency: CurrencyCode
  currencyOptions: CurrencyOption[]
  onCurrency: (currency: CurrencyCode) => void
  trend: TrendPoint[]
  ops: BranchOps[]
  inventory: InventoryRow[]
  loading: boolean
  hasOrderRows: boolean
  health: BranchHealth[]
  /** الصفحة الواحدة بتحط مفتاح العملة مرة واحدة فوق، فالشاشة ما بتكررش. */
  showCurrencySwitch?: boolean
  /** وحالة الفروع بقت قسم لوحده. */
  showStatusStrip?: boolean
}
