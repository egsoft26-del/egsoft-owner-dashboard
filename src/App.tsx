import { useCallback, useEffect, useMemo, useState } from 'react'
import { dataSource } from './data'
import { supabase } from './lib/supabase'
import { clearSession, readSession } from './lib/session'
import type { Branch, BranchDay, CurrencyCode } from './data/types'
import { useDashboardData } from './hooks/useDashboardData'
import { dayLabel, localDayKey, shortDayLabel } from './lib/format'
import { buildAlerts } from './lib/alerts'
import { healthFor } from './lib/health'
import {
  BranchBar,
  DayNav,
  SyncBanner,
  DaySheet,
  Header,
  TabBar,
  type Route
} from './components/ui'
import { ChevronRightIcon } from './components/icons'
import { HomeScreen } from './screens/Home'
import { SalesScreen } from './screens/Sales'
import { OpsScreen } from './screens/Ops'
import { InventoryScreen } from './screens/Inventory'
import { ExpensesScreen } from './screens/Expenses'
import { ReturnsScreen } from './screens/Returns'
import { AlertsScreen } from './screens/Alerts'
import { ComplaintsScreen } from './screens/Complaints'
import { loadOwnerComplaints } from './lib/complaints'
import { COMPLAINTS_CHANGED_EVENT } from './hooks/useComplaints'
import { MoreScreen } from './screens/More'
import { AdminScreen } from './screens/Admin'
import { checkAdmin } from './lib/admin'
import type { ScreenProps } from './screens/shared'

const ROUTES: Route[] = [
  'home',
  'sales',
  'ops',
  'inventory',
  'more',
  'expenses',
  'returns',
  'alerts',
  'complaints',
  'admin'
]
const TITLES: Record<Route, string> = {
  home: 'ملخص اليوم',
  sales: 'المبيعات',
  ops: 'التشغيل',
  inventory: 'المخزن',
  more: 'المزيد',
  expenses: 'المصروفات',
  returns: 'المرتجعات',
  alerts: 'التنبيهات',
  complaints: 'شكاوى العملاء',
  admin: 'صاحب النظام'
}

function readRoute(): Route {
  const raw = window.location.hash.replace(/^#\/?/, '').trim()
  return (ROUTES.find((route) => route === raw) ?? 'home') as Route
}

function groupByCurrency(days: BranchDay[]): Partial<Record<CurrencyCode, BranchDay[]>> {
  const groups: Partial<Record<CurrencyCode, BranchDay[]>> = {}
  for (const day of days) {
    groups[day.currency] = [...(groups[day.currency] ?? []), day]
  }
  return groups
}

export default function Dashboard() {
  const [route, setRoute] = useState<Route>(readRoute())
  const [branchId, setBranchId] = useState('all')
  const [date, setDate] = useState('')
  const [currency, setCurrency] = useState<CurrencyCode | null>(null)
  const [sheetOpen, setSheetOpen] = useState(false)
  // لما يختار يوم بنفسه، ما نغيّرش الاختيار تحته.
  const [dayPickedByUser, setDayPickedByUser] = useState(false)
  const [branches, setBranches] = useState<Branch[]>([])
  const [syncBusy, setSyncBusy] = useState(false)
  const [syncNote, setSyncNote] = useState<{ tone: 'info' | 'ok' | 'warn'; text: string } | null>(null)
  // الأدمن بيتحدد على السيرفر؛ لو مش أدمن الرابط ده مش بيتفتح
  const [isAdmin, setIsAdmin] = useState(false)
  // عدد الشكاوى اللي لسه ما اتقريتش: بيظهر على أيقونة الرسايل في الهيدر
  const [complaintUnread, setComplaintUnread] = useState(0)

  useEffect(() => {
    if (dataSource.meta.isDemo) return
    void checkAdmin().then(setIsAdmin)
  }, [])

  // الشكاوى بتتسأل كل دقيقة، وأي شكوى اتقريت في الشاشة بتحدّث العدّاد على طول.
  useEffect(() => {
    if (dataSource.meta.isDemo) return
    let alive = true
    const load = async () => {
      const result = await loadOwnerComplaints(1)
      if (alive && result.ok) setComplaintUnread(result.unread)
    }
    void load()
    const timer = window.setInterval(() => void load(), 60_000)
    window.addEventListener(COMPLAINTS_CHANGED_EVENT, load)
    return () => {
      alive = false
      window.clearInterval(timer)
      window.removeEventListener(COMPLAINTS_CHANGED_EVENT, load)
    }
  }, [])

  useEffect(() => {
    const onHash = () => setRoute(readRoute())
    window.addEventListener('hashchange', onHash)
    return () => window.removeEventListener('hashchange', onHash)
  }, [])

  const loadBranches = useCallback(async () => {
    try {
      setBranches(await dataSource.loadBranches())
    } catch {
      // الشاشة هتفضل على آخر حالة معروفة
    }
  }, [])

  useEffect(() => {
    void loadBranches()
  }, [loadBranches])

  const navigate = useCallback((next: Route) => {
    window.location.hash = `#/${next}`
    setRoute(next)
    window.scrollTo({ top: 0 })
  }, [])

  const selectedIds = useMemo(
    () => (branchId === 'all' ? branches.map((branch) => branch.id) : [branchId]),
    [branchId, branches]
  )

  const data = useDashboardData(selectedIds, date)

  // حالة الرفع لكل الفروع المختارة، مش للعملة المعروضة بس
  const health = useMemo(
    () => healthFor(branches.filter((branch) => selectedIds.includes(branch.id))),
    [branches, selectedIds]
  )

  const handleRefresh = useCallback(async () => {
    if (syncBusy) return
    setSyncBusy(true)
    setSyncNote(null)
    try {
      const before = new Map(branches.map((branch) => [branch.id, branch.lastSeenAt ?? '']))
      const result = await dataSource.requestSync(selectedIds)
      if (!result.supported) {
        data.reload()
        setSyncNote({
          tone: 'info',
          text: dataSource.meta.isDemo
            ? 'دي بيانات تجريبية، التحديث بيعيد قراءة نفس البيانات المحلية.'
            : 'التحديث بيقرا آخر حاجة وصلت من الفرع.'
        })
        return
      }
      if (!result.requested) {
        setSyncNote({ tone: 'warn', text: 'مقدرناش نبعت طلب الرفع للفرع. جرّب تاني.' })
        return
      }
      setSyncNote({
        tone: 'info',
        text: `بعتنا طلب رفع لـ ${result.requested} فرع، ومستنيين يرفع…`
      })
      let fresh = false
      for (let attempt = 0; attempt < 7 && !fresh; attempt += 1) {
        await new Promise((resolve) => setTimeout(resolve, 3000))
        const list = await dataSource.loadBranches()
        fresh = list.some((branch) => before.get(branch.id) !== (branch.lastSeenAt ?? ''))
      }
      await loadBranches()
      data.reload()
      setSyncNote(
        fresh
          ? { tone: 'ok', text: 'وصلت بيانات جديدة من الفرع.' }
          : {
              tone: 'warn',
              text: 'الفرع ما رفعش حاجة جديدة. اللي على الشاشة هو آخر حاجة وصلت، مش أرقام محدثة.'
            }
      )
    } catch (reason) {
      setSyncNote({ tone: 'warn', text: `تعذر طلب الرفع: ${(reason as Error).message}` })
    } finally {
      setSyncBusy(false)
    }
  }, [syncBusy, branches, selectedIds, data, loadBranches])

  // يوم التشغيل الحالي للفرع: أحدث يوم فيه مبيعات فعلية. يوم التشغيل في تطبيق الفرع
  // بيتسلسل من أول تنصيب ومش بالضرورة تاريخ النهارده، فمبناخدش تاريخ التقويم.
  // لو مفيش أي يوم فيه مبيعات، بنعرض أحدث يوم فيه صفوف.
  useEffect(() => {
    if (!data.days.length) return
    const newest = data.days[0].date
    if (dayPickedByUser && date && data.days.some((day) => day.date === date)) return
    let alive = true
    dataSource
      .loadTrend(selectedIds, newest, 7)
      .then((points) => {
        if (!alive) return
        const withSales = points
          .filter((point) => point.sales > 0)
          .map((point) => point.date)
          .sort()
        const target = withSales.length ? withSales[withSales.length - 1] : newest
        setDate(data.days.some((day) => day.date === target) ? target : newest)
      })
      .catch(() => {
        if (alive) setDate(newest)
      })
    return () => {
      alive = false
    }
  }, [data.days, selectedIds, dayPickedByUser, date])

  // مصدر الأيام بيرجع يوم لكل فرع؛ الشاشات بتشتغل بقايمة أيام واحدة مكررة بدون تكرار
  const dayOptions = useMemo(() => {
    const seen = new Set<string>()
    const list: typeof data.days = []
    for (const day of data.days) {
      if (!day.date || seen.has(day.date)) continue
      seen.add(day.date)
      list.push(day)
    }
    return list
  }, [data.days])

  const latestDate = dayOptions[0]?.date ?? date
  const isToday = Boolean(date) && date === latestDate
  const latestIsCalendarToday = Boolean(latestDate) && latestDate === localDayKey()
  const dayBranches = data.day?.branches ?? []
  const groups = groupByCurrency(dayBranches)
  const available = Object.keys(groups) as CurrencyCode[]
  const activeCurrency: CurrencyCode =
    currency && groups[currency] ? currency : (available[0] ?? 'EGP')
  const activeDays = groups[activeCurrency] ?? []
  const currencyOptions = available.map((code) => ({
    currency: code,
    amount: (groups[code] ?? []).reduce((sum, day) => sum + day.sales, 0),
    branches: (groups[code] ?? []).length
  }))

  const branchLabel =
    branchId === 'all' ? 'كل الفروع' : (branches.find((branch) => branch.id === branchId)?.name ?? 'فرع')

  // جلسة الموقع (اسم مستخدم أو كود فرع): بتظهر في «المزيد» بدل بطاقة الإيميل
  const session = readSession()
  const account = session
    ? {
        kind: session.kind,
        label: session.label,
        branches: session.branches,
        expiresAt: session.expiresAt,
        shopCode: session.shopCode,
        shopName: session.shopName,
        email: session.email
      }
    : null

  const signOut = useCallback(async () => {
    const current = readSession()
    if (current) {
      try {
        // بنلغي التوكن على السيرفر كمان، مش بنمسحه من الجهاز بس
        await supabase?.rpc('dashboard_logout', { p_token: current.token })
      } catch {
        // التوكن ممكن يكون منتهي أصلًا؛ بنمسحه من الجهاز برضه
      }
      clearSession()
    }
    try {
      await supabase?.auth.signOut()
    } catch {
      // مفيش جلسة إيميل أصلًا
    }
    window.location.reload()
  }, [])

  const screenProps: ScreenProps = {
    date,
    isToday,
    allBranches: branchId === 'all',
    branchLabel,
    days: activeDays,
    currency: activeCurrency,
    currencyOptions,
    onCurrency: setCurrency,
    trend: data.trend,
    ops: data.ops,
    inventory: data.inventory,
    loading: data.loading,
    hasOrderRows: dataSource.meta.hasOrderRows,
    health
  }

  const alertCount = buildAlerts(activeDays, data.ops, data.inventory, activeCurrency).length
  const todayKey = latestDate || localDayKey()
  const sub =
    route === 'ops'
      ? `${branchLabel} · ${dayLabel(todayKey)}`
      : `${branchLabel} · ${date ? dayLabel(date) : dayLabel(todayKey)}`

  const title = route === 'home' && !isToday && date ? `ملخص ${shortDayLabel(date)}` : TITLES[route]
  const isSubRoute =
    route === 'expenses' || route === 'returns' || route === 'alerts' || route === 'complaints'

  return (
    <div className="shell">
      <main className="screen">
        <Header
          title={title}
          sub={sub}
          alertCount={alertCount}
          onAlerts={() => navigate('alerts')}
          complaintCount={complaintUnread}
          onComplaints={() => navigate('complaints')}
          onRefresh={() => void handleRefresh()}
          refreshing={syncBusy}
        />

        <SyncBanner items={health} />

        {syncNote ? <div className={`notice ${syncNote.tone === 'warn' ? 'warn' : 'info'}`}>{syncNote.text}</div> : null}

        <BranchBar branches={branches} value={branchId} onChange={setBranchId} />

        {route === 'ops' ? null : (
          <DayNav
            date={date}
            latestDate={todayKey}
            isToday={isToday}
            latestIsCalendarToday={latestIsCalendarToday}
            onOlder={() => {
              const index = dayOptions.findIndex((day) => day.date === date)
              const next = dayOptions[Math.min(index + 1, dayOptions.length - 1)]
              if (next && next.date !== date) {
                setDayPickedByUser(true)
                setDate(next.date)
              }
            }}
            onNewer={() => {
              const index = dayOptions.findIndex((day) => day.date === date)
              const next = dayOptions[Math.max(index - 1, 0)]
              if (next && next.date !== date) {
                setDayPickedByUser(true)
                setDate(next.date)
              }
            }}
            onToday={() => {
              setDayPickedByUser(true)
              setDate(todayKey)
            }}
            onOpen={() => setSheetOpen(true)}
          />
        )}

        {isSubRoute ? (
          <button type="button" className="backrow" onClick={() => navigate('more')}>
            <ChevronRightIcon size={15} />
            رجوع للمزيد
          </button>
        ) : null}

        {data.error ? <div className="notice warn">تعذر تحميل البيانات: {data.error}</div> : null}
        {data.loading && !data.day && date ? <div className="notice info">جارٍ تحميل البيانات…</div> : null}

        {!date && !data.daysLoaded ? <div className="notice info">جارٍ تحميل الأيام…</div> : null}
        {!date && data.daysLoaded ? (
          <div className="notice info">
            لسه مفيش يوم بيانات وصل من الفروع. أول ما فرع يرفع، الأرقام هتظهر هنا. الفروع نفسها ومواعيد آخر رفع
            موجودة في «المزيد».
          </div>
        ) : null}

        {date && route === 'home' ? <HomeScreen {...screenProps} /> : null}
        {date && route === 'sales' ? <SalesScreen {...screenProps} /> : null}
        {date && route === 'ops' ? <OpsScreen {...screenProps} /> : null}
        {date && route === 'inventory' ? <InventoryScreen {...screenProps} /> : null}
        {date && route === 'expenses' ? <ExpensesScreen {...screenProps} /> : null}
        {date && route === 'returns' ? <ReturnsScreen {...screenProps} /> : null}
        {date && route === 'alerts' ? <AlertsScreen {...screenProps} /> : null}
        {route === 'complaints' ? <ComplaintsScreen /> : null}
        {route === 'admin' ? (
          isAdmin ? (
            <AdminScreen />
          ) : (
            <div className="notice warn">الصفحة دي لصاحب النظام بس.</div>
          )
        ) : null}
        {route === 'more' ? (
          <MoreScreen
            {...screenProps}
            onNavigate={navigate}
            alertCount={alertCount}
            complaintCount={complaintUnread}
            sourceLabel={dataSource.meta.label}
            sourceNote={dataSource.meta.note}
            branches={branches}
            isDemo={dataSource.meta.isDemo}
            isAdmin={isAdmin}
            account={account}
            onSignOut={dataSource.meta.isDemo ? undefined : () => void signOut()}
          />
        ) : null}

        <footer className="page-foot">
          <span>EGSOFT · لوحة المالك</span>
          <span>{dataSource.meta.label}</span>
        </footer>
      </main>

      <TabBar route={route} onNavigate={navigate} />

      {sheetOpen ? (
        <DaySheet
          days={dayOptions}
          value={date}
          onSelect={(value) => { setDayPickedByUser(true); setDate(value) }}
          onClose={() => setSheetOpen(false)}
        />
      ) : null}
    </div>
  )
}
