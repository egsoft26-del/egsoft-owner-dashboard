import type { Branch, BranchOps, BusinessDay, DayData, InventoryRow, TrendPoint } from '../data/types'
import { dataSource } from '../data'
import { useCallback, useEffect, useState } from 'react'

/**
 * تحميل الصفحة على مراحل، مش كلة مرة واحدة.
 *
 * المرحلة الأولى هي ملخص المبيعات (قايمة الأيام): ده الرقم اللي المالك بيبص عليه
 * الأول، فبيتطلب لوحده وبيترسم أول ما يرجع. باقي الأقسام (تفاصيل اليوم، الرسم،
 * التشغيل، المخزن) بتتطلب بعده، وكل قسم بيظهر لما يجهز، وله علامة تحميل خاصة
 * بيه — عشان ما يظهرش صفر أو «مفيش بيانات» وهو لسه بيحمّل.
 */
export interface SectionLoading {
  /** ملخص المبيعات: أول حاجة بتتطلب */
  days: boolean
  day: boolean
  trend: boolean
  ops: boolean
  inventory: boolean
}

export interface DashboardData {
  branches: Branch[]
  days: BusinessDay[]
  day: DayData | null
  trend: TrendPoint[]
  ops: BranchOps[]
  inventory: InventoryRow[]
  /** تحميل ملخص المبيعات (المرحلة الأولى) */
  loading: boolean
  /** علامة تحميل لكل قسم على حدة */
  sections: SectionLoading
  /** خلص تحميل قايمة الأيام، حتى لو رجعت فاضية */
  daysLoaded: boolean
  error: string
  reload: () => void
}

const ALL_LOADING: SectionLoading = { days: true, day: true, trend: true, ops: true, inventory: true }

export function useDashboardData(branchIds: string[], date: string): DashboardData {
  const [branches, setBranches] = useState<Branch[]>([])
  const [days, setDays] = useState<BusinessDay[]>([])
  const [day, setDay] = useState<DayData | null>(null)
  const [trend, setTrend] = useState<TrendPoint[]>([])
  const [ops, setOps] = useState<BranchOps[]>([])
  const [inventory, setInventory] = useState<InventoryRow[]>([])
  const [sections, setSections] = useState<SectionLoading>(ALL_LOADING)
  const [daysLoaded, setDaysLoaded] = useState(false)
  const [error, setError] = useState('')
  const [version, setVersion] = useState(0)
  const key = branchIds.join(',')

  const reload = useCallback(() => setVersion((value) => value + 1), [])

  const patch = useCallback((part: Partial<SectionLoading>) => {
    setSections((current) => ({ ...current, ...part }))
  }, [])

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

  // المرحلة 1: ملخص المبيعات لوحده، وبأول ما يرجع بنرسمه
  useEffect(() => {
    let alive = true
    patch({ days: true })
    dataSource
      .loadDays(branchIds)
      .then((list) => {
        if (!alive) return
        setDays(list)
        setDaysLoaded(true)
        patch({ days: false })
      })
      .catch((reason: Error) => {
        if (!alive) return
        setError(reason.message)
        setDaysLoaded(true)
        patch({ days: false })
      })
    return () => {
      alive = false
    }
  }, [key, version, patch])

  // المرحلة 2: الباقي بعد ما الملخص يخلص، وكل قسم بيظهر لوحده
  useEffect(() => {
    if (!daysLoaded) return
    let alive = true

    if (date) {
      patch({ day: true, trend: true })
      dataSource
        .loadDay(branchIds, date)
        .then((value) => {
          if (alive) setDay(value)
        })
        .catch((reason: Error) => {
          if (alive) setError(reason.message)
        })
        .finally(() => {
          if (alive) patch({ day: false })
        })
      dataSource
        .loadTrend(branchIds, date, 7)
        .then((value) => {
          if (alive) setTrend(value)
        })
        .catch((reason: Error) => {
          if (alive) setError(reason.message)
        })
        .finally(() => {
          if (alive) patch({ trend: false })
        })
    } else {
      patch({ day: false, trend: false })
    }

    patch({ ops: true, inventory: true })
    dataSource
      .loadTodayOps(branchIds)
      .then((value) => {
        if (alive) setOps(value)
      })
      .catch((reason: Error) => {
        if (alive) setError(reason.message)
      })
      .finally(() => {
        if (alive) patch({ ops: false })
      })
    dataSource
      .loadInventory(branchIds)
      .then((value) => {
        if (alive) setInventory(value)
      })
      .catch((reason: Error) => {
        if (alive) setError(reason.message)
      })
      .finally(() => {
        if (alive) patch({ inventory: false })
      })

    return () => {
      alive = false
    }
  }, [key, date, version, daysLoaded, patch])

  return {
    branches,
    days,
    day,
    trend,
    ops,
    inventory,
    loading: sections.days,
    sections,
    daysLoaded,
    error,
    reload
  }
}
