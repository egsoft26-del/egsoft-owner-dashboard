import type { DashboardSource, TrendPoint } from '../types'
import {
  MOCK_BRANCHES,
  buildBranches,
  buildBranchDay,
  buildDays,
  buildInventory,
  buildOps,
  businessToday
} from './dataset'

const AVAILABLE_DAYS = 30

export const mockSource: DashboardSource = {
  meta: {
    label: 'بيانات تجريبية',
    isDemo: true,
    note: 'كل الأرقام هنا تجريبية ومولّدة محليًا، مفيش اتصال بقاعدة بيانات.',
    hasOrderRows: true
  },

  async loadBranches() {
    return buildBranches()
  },

  async loadDays(branchIds) {
    const today = businessToday()
    return MOCK_BRANCHES.filter((config) => branchIds.includes(config.id))
      .flatMap((config) => buildDays(config, today, AVAILABLE_DAYS))
      .sort((a, b) => (a.date < b.date ? 1 : a.date > b.date ? -1 : 0))
  },

  async loadDay(branchIds, date) {
    const today = businessToday()
    const configs = MOCK_BRANCHES.filter((config) => branchIds.includes(config.id))
    return {
      date,
      branches: configs.map((config) => buildBranchDay(config, date, today))
    }
  },

  async loadTrend(branchIds, endDate, days) {
    const today = businessToday()
    const configs = MOCK_BRANCHES.filter((config) => branchIds.includes(config.id))
    const points: TrendPoint[] = []
    for (let offset = days - 1; offset >= 0; offset -= 1) {
      const date = new Date(`${endDate}T12:00:00`)
      date.setDate(date.getDate() - offset)
      const key = `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(
        date.getDate()
      ).padStart(2, '0')}`
      for (const config of configs) {
        points.push({
          date: key,
          branchId: config.id,
          currency: config.currency,
          sales: buildBranchDay(config, key, today).sales
        })
      }
    }
    return points
  },

  async loadTodayOps(branchIds) {
    const today = businessToday()
    return MOCK_BRANCHES.filter((config) => branchIds.includes(config.id)).map((config) =>
      buildOps(config, today)
    )
  },

  async requestSync() {
    return { requested: 0, supported: false }
  },

  async loadInventory(branchIds) {
    return MOCK_BRANCHES.filter((config) => branchIds.includes(config.id)).flatMap((config) =>
      buildInventory(config)
    )
  }
}
