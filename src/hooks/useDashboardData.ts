import type { Branch, BranchOps, BusinessDay, DayData, InventoryRow, TrendPoint } from '../data/types'
import { dataSource } from '../data'
import { useCallback, useEffect, useState } from 'react'

export interface DashboardData {
  branches: Branch[]
  days: BusinessDay[]
  day: DayData | null
  trend: TrendPoint[]
  ops: BranchOps[]
  inventory: InventoryRow[]
  loading: boolean
  /** خلص تحميل قايمة الأيام، حتى لو رجعت فاضية */
  daysLoaded: boolean
  error: string
  reload: () => void
}

export function useDashboardData(branchIds: string[], date: string): DashboardData {
  const [branches, setBranches] = useState<Branch[]>([])
  const [days, setDays] = useState<BusinessDay[]>([])
  const [day, setDay] = useState<DayData | null>(null)
  const [trend, setTrend] = useState<TrendPoint[]>([])
  const [ops, setOps] = useState<BranchOps[]>([])
  const [inventory, setInventory] = useState<InventoryRow[]>([])
  const [loading, setLoading] = useState(true)
  const [daysLoaded, setDaysLoaded] = useState(false)
  const [error, setError] = useState('')
  const [version, setVersion] = useState(0)
  const key = branchIds.join(',')

  const reload = useCallback(() => setVersion((value) => value + 1), [])

  useEffect(() => {
    let alive = true
    dataSource
      .loadBranches()
      .then((list) => {
        if (alive) setBranches(list)
      })
      .catch((reason: Error) => {
        if (alive) setError(reason.message)
      })
    return () => {
      alive = false
    }
  }, [version])

  useEffect(() => {
    let alive = true
    dataSource
      .loadDays(branchIds)
      .then((list) => {
        if (alive) setDays(list)
      })
      .catch((reason: Error) => {
        if (alive) setError(reason.message)
      })
      .finally(() => {
        if (alive) setDaysLoaded(true)
      })
    return () => {
      alive = false
    }
  }, [key, version])

  useEffect(() => {
    if (!date) return
    let alive = true
    setLoading(true)
    Promise.all([dataSource.loadDay(branchIds, date), dataSource.loadTrend(branchIds, date, 7)])
      .then(([dayData, trendData]) => {
        if (!alive) return
        setDay(dayData)
        setTrend(trendData)
        setError('')
      })
      .catch((reason: Error) => {
        if (alive) setError(reason.message)
      })
      .finally(() => {
        if (alive) setLoading(false)
      })
    return () => {
      alive = false
    }
  }, [key, date, version])

  useEffect(() => {
    let alive = true
    Promise.all([dataSource.loadTodayOps(branchIds), dataSource.loadInventory(branchIds)])
      .then(([opsData, inventoryData]) => {
        if (!alive) return
        setOps(opsData)
        setInventory(inventoryData)
      })
      .catch((reason: Error) => {
        if (alive) setError(reason.message)
      })
      .finally(() => {
        if (alive) setDaysLoaded(true)
      })
    return () => {
      alive = false
    }
  }, [key, version])

  return { branches, days, day, trend, ops, inventory, loading, daysLoaded, error, reload }
}
