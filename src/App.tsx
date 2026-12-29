import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import egsoftLogo from './assets/egsoft-logo.png'
import { dataSource } from './data'
import { supabase } from './lib/supabase'
import { clearSession, readSession } from './lib/session'
import type { Branch, BranchDay, CurrencyCode } from './data/types'
import { useDashboardData } from './hooks/useDashboardData'
import { dayLabel, durationLabel, localDayKey, shortDayLabel, timeLabel } from './lib/format'
import { buildAlerts } from './lib/alerts'
import { branchHealth, healthFor, refreshVerdict, type RefreshCheck } from './lib/health'
import { BranchBar, CurrencySwitch, DayNav, SyncBanner, SyncTruth, DaySheet, type Route } from './components/ui'
import { AlertIcon, LogoutIcon, MailIcon } from './components/icons'
import { Section } from './components/Section'
import { HomeScreen } from './screens/Home'
import { BranchesSection } from './screens/Branches'
import { OrdersSection } from './screens/Orders'
import { SalesScreen } from './screens/Sales'
import { OpsScreen } from './screens/Ops'
import { InventoryScreen } from './screens/Inventory'
import { ExpensesScreen } from './screens/Expenses'
import { ReturnsScreen } from './screens/Returns'
import { AlertsScreen } from './screens/Alerts'
import { ComplaintsScreen } from './screens/Complaints'
import { loadOwnerComplaints } from './lib/complaints'
import { COMPLAINTS_CHANGED_EVENT } from './hooks/useComplaints'
import { AddBranchSheet } from './components/AddBranchSheet'
import { RemoveBranchSheet, type RemovedBranch } from './components/RemoveBranchSheet'
import { MoreScreen } from './screens/More'
import { AdminScreen } from './screens/Admin'
import { checkAdmin } from './lib/admin'
import { onLiveSignal, sendLiveSignal } from './lib/liveSignals'
import { ensurePublicSiteUrl } from './lib/siteUrl'
import type { ScreenProps } from './screens/shared'

interface PageSection {
  id: string
  label: string
  /** الافتراضي: الأربعة اللي بيحتاجهم. الباقي بيتفتح بطلب. */
  primary: boolean
  adminOnly?: boolean
}

const SECTIONS: PageSection[] = [
  { id: 'summary', label: 'مبيعات النهاردة', primary: true },
  { id: 'branches', label: 'الفروع', primary: true },
  { id: 'orders', label: 'الطلبات', primary: true },
  { id: 'complaints', label: 'الشكاوى', primary: true },
  { id: 'sales', label: 'المبيعات التفصيلية', primary: false },
  { id: 'ops', label: 'التشغيل', primary: false },
  { id: 'inventory', label: 'المخزن', primary: false },
  { id: 'expenses', label: 'المصروفات', primary: false },
  { id: 'returns', label: 'المرتجعات', primary: false },
  { id: 'alerts', label: 'التنبيهات', primary: false },
  { id: 'more', label: 'الإعدادات', primary: false },
  { id: 'admin', label: 'صاحب النظام', primary: false, adminOnly: true }
]

/** روابط «المزيد» القديمة بقت قفزات لنفس القسم في الصفحة. */
/**
 * متابعة الرفع في الخلفية. زرار «تحديث» بيرجع على طول، والأرقام بتتحدث لوحدها
 * أول ما الفرع يرفع: بنسأل على `last_seen_at` كل دقيقة، وهو نداء خفيف.
 * (مافيش Realtime هنا: الزائر بيقرا بدوال جلسة، ودور anon مالوش صلاحية قراءة
 * على branches، فالتغييرات مش هتوصله.)
 */
const WATCH_INTERVAL_MS = 60_000

const SECTION_OF: Record<Route, string> = {
  home: 'summary',
  sales: 'sales',
  ops: 'ops',
  inventory: 'inventory',
  expenses: 'expenses',
  returns: 'returns',
  alerts: 'alerts',
  complaints: 'complaints',
  more: 'more',
  admin: 'admin'
}

function groupByCurrency(days: BranchDay[]): Partial<Record<CurrencyCode, BranchDay[]>> {
  const groups: Partial<Record<CurrencyCode, BranchDay[]>> = {}
  for (const day of days) {
    groups[day.currency] = [...(groups[day.currency] ?? []), day]
  }
  return groups
}

export default function Dashboard() {
  const [branchId, setBranchId] = useState('all')
  const [date, setDate] = useState('')
  const [currency, setCurrency] = useState<CurrencyCode | null>(null)
  const [sheetOpen, setSheetOpen] = useState(false)
  // «إضافة فرع» من شريط الفروع: لحساب المالك بس
  const [addBranchOpen, setAddBranchOpen] = useState(false)
  // «إزالة فرع» من نفس الشريط: لحساب المالك بس
  const [removeBranchOpen, setRemoveBranchOpen] = useState(false)
  const [navOpen, setNavOpen] = useState(false)
  const [accountOpen, setAccountOpen] = useState(false)
  // لما يختار يوم بنفسه، ما نغيّرش الاختيار تحته.
  const [dayPickedByUser, setDayPickedByUser] = useState(false)
  const [branches, setBranches] = useState<Branch[]>([])
  const [syncBusy, setSyncBusy] = useState(false)
  const [syncNote, setSyncNote] = useState<{ tone: 'info' | 'ok' | 'warn'; text: string } | null>(null)
  // الأدمن بيتحدد على السيرفر؛ لو مش أدمن الرابط ده مش بيتفتح
  const [isAdmin, setIsAdmin] = useState(false)
  // عدد الشكاوى اللي لسه ما اتقريتش: بيظهر على أيقونة الرسايل في الهيدر
  const [complaintUnread, setComplaintUnread] = useState(0)
  // القسم اللي هو واقف عليه، عشان يبان في الشريط الثابت
  const [activeSection, setActiveSection] = useState<string>('summary')
  // نتيجة آخر تحديث لكل فرع: هل وصل رفع بعده ولا لأ
  const [syncChecks, setSyncChecks] = useState<Record<string, RefreshCheck>>({})
  const [progress, setProgress] = useState(0)
  // الأقسام الزيادة مقفولة لحد ما يطلبها
  const [showExtras, setShowExtras] = useState(false)
  const pendingJump = useRef<string | null>(null)

  // عنوان الموقع: بيتظبط مرة واحدة من المتصفح أول دخول، فالأكواد والروابط
  // اللي بتطلع من المشروع بتشاور على العنوان اللي المالك فاتحه فعلاً.
  useEffect(() => { void ensurePublicSiteUrl() }, [])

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


  // بعد إزالة فرع: القايمة بتتقرا تاني، والاختيار بيرجع «كل الفروع»، والمالك
  // بيشوف سطر بيقول اللي حصل بدل ما الشاشة تتغيّر من غير كلام.
  const onBranchRemoved = useCallback(
    (removed: RemovedBranch) => {
      setBranchId('all')
      setSyncNote({ tone: 'ok', text: `«${removed.name}» اتشال من حسابك.` })
      void loadBranches()
    },
    [loadBranches]
  )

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

  // آخر قايمة فروع شافها الشاشة: المتابعة بتقارن بيها عشان تعرف إن وصل رفع جديد
  const branchesRef = useRef<Branch[]>([])
  useEffect(() => {
    branchesRef.current = branches
  }, [branches])

  /**
   * متابعة الرفع في الخلفية: كل دقيقة بنسأل على `last_seen_at` بس. لو اتغيّر،
   * معناها إن الفرع رفع فعلًا، فبنعيد قراءة الأرقام. مفيش سبينر ومفيش انتظار:
   * الشاشة بتفضل زي ما هي، والأرقام هي اللي بتتحدث.
   */
  const reloadData = data.reload
  useEffect(() => {
    if (dataSource.meta.isDemo) return
    let stopped = false
    const stamp = (list: Branch[]) => list.map((branch) => `${branch.id}:${branch.lastSeenAt ?? ''}`).join('|')
    let last = stamp(branchesRef.current)

    const tick = async () => {
      if (stopped || document.visibilityState !== 'visible') return
      let list: Branch[]
      try {
        list = await dataSource.loadBranches()
      } catch {
        return
      }
      if (stopped) return
      const next = stamp(list)
      if (next === last) return
      last = next
      const verdicts = refreshVerdict(branchesRef.current, list, Date.now())
      const arrived = verdicts.filter((verdict) => verdict.arrived)
      setBranches(list)
      if (!arrived.length) return
      setSyncChecks((current) => {
        const updated = { ...current }
        for (const verdict of arrived) {
          updated[verdict.branchId] = { branchId: verdict.branchId, requestedAt: Date.now(), arrived: true }
        }
        return updated
      })
      reloadData()
      setSyncNote({
        tone: 'ok',
        text: `وصل رفع جديد من ${arrived
          .map((verdict) => `«${verdict.name}»${verdict.lastSeenAt ? ` الساعة ${timeLabel(verdict.lastSeenAt)}` : ''}`)
          .join('، ')}، والأرقام اتحدثت.`
      })
    }

    const timer = window.setInterval(() => void tick(), WATCH_INTERVAL_MS)
    const onVisible = () => {
      if (document.visibilityState === 'visible') void tick()
    }
    document.addEventListener('visibilitychange', onVisible)
    // إشارة إن البرنامج رفع: بنقرا على طول بدل ما نستنى الدقيقة الجاية.
    // (المتابعة كل دقيقة بتفضل شغالة كاحتياط لو الإشارة ضاعت.)
    const stopSignal = onLiveSignal('synced', (_event, payload) => {
      const id = String(payload.branchId ?? '')
      if (id && selectedIds.length && !selectedIds.includes(id)) return
      void tick()
    })
    return () => {
      stopped = true
      window.clearInterval(timer)
      stopSignal()
      document.removeEventListener('visibilitychange', onVisible)
    }
  }, [reloadData, setBranches, selectedIds])

  const handleRefresh = useCallback(async () => {
    if (syncBusy) return
    setSyncBusy(true)
    setSyncNote(null)
    try {
      // طلب الرفع بيتبعت في الخلفية: مابنستناش الفرع، بنقرا اللي على السيرفر دلوقتي وبنقول
      // آخر رفع امتى والجهاز متصل ولا لأ. أول ما يوصل رفع جديد، الأرقام بتتحدث لوحدها.
      // إشارة للبرنامج: ياخد طلب الرفع على طول بدل ما يستنى دورته (كل دقيقة).
      for (const id of selectedIds) sendLiveSignal('sync', { branchId: id })
      const syncPromise = dataSource.requestSync(selectedIds).catch(() => null)
      const before = branchesRef.current
      const fresh = await dataSource.loadBranches()
      setBranches(fresh)
      // لو الفرع رفع من آخر مرة الشاشة قريت فيها، الأرقام بتتحدث على طول
      const moved = refreshVerdict(before, fresh, Date.now()).some((verdict) => verdict.arrived)
      if (moved) data.reload()
      const result = await syncPromise

      if (result && !result.supported) {
        setSyncNote({
          tone: 'info',
          text: dataSource.meta.isDemo
            ? 'دي بيانات تجريبية، التحديث بيعيد قراءة نفس البيانات المحلية.'
            : 'التحديث بيقرا آخر حاجة وصلت من الفرع.'
        })
        return
      }

      const selected = fresh.filter((branch) => selectedIds.includes(branch.id))
      const parts = selected.map((branch) => {
        const health = branchHealth(branch)
        if (health.state === 'never') return `«${branch.name}» الجهاز مش متصل · لسه ما رفعش ولا مرة`
        const state = health.state === 'live' ? 'الجهاز متصل' : 'الجهاز مش متصل'
        return `«${branch.name}» ${state} · آخر رفع ${timeLabel(health.lastSeenAt ?? '')} · بقاله ${durationLabel(
          health.minutes ?? 0
        )}`
      })
      const requested = result?.requested ?? 0
      setSyncNote({
        tone: requested ? 'info' : 'warn',
        text: requested
          ? `${parts.join('، ')}. بعتنا طلب رفع، وأول ما الفرع يرفع الأرقام هتتحدث لوحدها.`
          : `${parts.join('، ')}. الطلب مابعتش للفرع (فيه طلب مفتوح بالفعل)، واللي على الشاشة آخر حاجة وصلت.`
      })
    } catch (reason) {
      setSyncNote({ tone: 'warn', text: `تعذر طلب الرفع: ${(reason as Error).message}` })
    } finally {
      setSyncBusy(false)
    }
  }, [syncBusy, selectedIds, loadBranches, setBranches])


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

  // جلسة الموقع (اسم مستخدم أو كود فرع): بتظهر في «الإعدادات» بدل بطاقة الإيميل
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

  const sections = useMemo(
    () => SECTIONS.filter((section) => !section.adminOnly || isAdmin),
    [isAdmin]
  )
  const primary = sections.filter((section) => section.primary)
  const extras = sections.filter((section) => !section.primary)
  const visible = showExtras ? [...primary, ...extras] : primary

  const current = visible.find((section) => section.id === activeSection) ?? visible[0]

  // القسم الظاهر دلوقتي: بنراقب الأقسام بدل ما نقرا مكان السكرول كل لحظة.
  const sectionKey = visible.map((section) => section.id).join(',')
  useEffect(() => {
    const nodes = sectionKey
      .split(',')
      .map((id) => document.getElementById(id))
      .filter((node): node is HTMLElement => Boolean(node))
    if (!nodes.length || typeof IntersectionObserver === 'undefined') return
    const observer = new IntersectionObserver(
      (entries) => {
        const shown = entries
          .filter((entry) => entry.isIntersecting)
          .sort((a, b) => b.intersectionRatio - a.intersectionRatio)[0]
        if (shown) setActiveSection(shown.target.id)
      },
      { rootMargin: '-160px 0px -55% 0px', threshold: [0.05, 0.3, 0.6] }
    )
    nodes.forEach((node) => observer.observe(node))
    return () => observer.disconnect()
  }, [sectionKey, date])

  // شريط التقدم: نسبة اللي اتقرا من الصفحة
  useEffect(() => {
    const onScroll = () => {
      const height = document.documentElement.scrollHeight - window.innerHeight
      setProgress(height > 0 ? Math.min(100, Math.max(0, (window.scrollY / height) * 100)) : 0)
    }
    onScroll()
    window.addEventListener('scroll', onScroll, { passive: true })
    window.addEventListener('resize', onScroll)
    return () => {
      window.removeEventListener('scroll', onScroll)
      window.removeEventListener('resize', onScroll)
    }
  }, [sectionKey, showExtras])

  const jump = useCallback(
    (id: string) => {
      setNavOpen(false)
      const node = document.getElementById(id)
      if (node) {
        setActiveSection(id)
        node.scrollIntoView({ behavior: 'smooth', block: 'start' })
        return
      }
      // قسم مخفي؟ بنفتح الزيادة الأول وبعدين نقفز.
      const target = sections.find((section) => section.id === id)
      if (target && !target.primary) {
        pendingJump.current = id
        setShowExtras(true)
      }
    },
    [sections]
  )

  // بعد ما الأقسام الزيادة تظهر، بنكمّل القفزة اللي كان طالبها.
  useEffect(() => {
    if (!showExtras || !pendingJump.current) return
    const id = pendingJump.current
    pendingJump.current = null
    const timer = window.setTimeout(() => {
      const node = document.getElementById(id)
      if (!node) return
      setActiveSection(id)
      node.scrollIntoView({ behavior: 'smooth', block: 'start' })
    }, 80)
    return () => window.clearTimeout(timer)
  }, [showExtras])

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
    loadingSections: data.sections,
    hasOrderRows: dataSource.meta.hasOrderRows,
    health,
    // الصفحة بتحط مفتاح العملة وحالة الفروع مرة واحدة فوق
    showCurrencySwitch: false,
    showStatusStrip: false
  }

  const alertCount = buildAlerts(activeDays, data.ops, data.inventory, activeCurrency).length
  const dateHint = date ? dayLabel(date) : 'مفيش يوم بيانات'
  const noDay = <p className="muted">مفيش بيانات ليوم مختار لسه. أول ما فرع يرفع، الأرقام هتظهر هنا.</p>

  return (
    <div className="shell page-shell">
      {/* البناء التجريبي لازم يبان: أرقام مش أرقام فروع المالك، وما ينفعش تتقري كأنها حقيقية */}
      {dataSource.meta.isDemo ? (
        <div className="demostrip" role="status">
          نسخة تجريبية: مفيش اتصال بقاعدة البيانات، والأرقام اللي تحت مش أرقام فروعك.
        </div>
      ) : null}
      <header className="topbar">
        <button type="button" className="brand" onClick={() => jump('summary')}>
          <img className="brandlogo" src={egsoftLogo} alt="EGSOFT" width={34} height={34} />
          <span className="brandtext">
            <b>{branchLabel}</b>
            <span>{dateHint}</span>
          </span>
        </button>
        <div className="topacts">
          <button type="button" className="iconbtn" onClick={() => jump('alerts')} aria-label="التنبيهات">
            <AlertIcon size={17} />
            {alertCount ? <span className="badge">{alertCount}</span> : null}
          </button>
          <button type="button" className="iconbtn" onClick={() => jump('complaints')} aria-label="شكاوى العملاء">
            <MailIcon size={17} />
            {complaintUnread ? <span className="badge">{complaintUnread}</span> : null}
          </button>
          <button type="button" className="btn refresh" onClick={() => void handleRefresh()} disabled={syncBusy}>
            {syncBusy ? 'بيحدّث…' : 'تحديث'}
          </button>
          {/* الحساب: من هنا بيدخل بحساب مطعم تاني، فالفروع اللي بتظهر هي فروع الحساب ده بس. */}
          <button
            type="button"
            className="btn accountbtn"
            onClick={() => setAccountOpen(true)}
            aria-label="الحساب وتبديل المطعم"
            title={account?.label || 'الحساب'}
          >
            <span className="accountbtn-name">{account?.label || branchLabel}</span>
            <span className="caret" aria-hidden="true">
              ▾
            </span>
          </button>
        </div>
        {/* الخروج مكتوب بكلامه، مش أيقونة: المالك كان بيدوّر عليه. */}
        <button type="button" className="btn logoutbtn" onClick={() => void signOut()}>
          <LogoutIcon size={15} />
          <span>تسجيل الخروج</span>
        </button>
      </header>

      {/* الشريط الثابت: انت واقف فين دلوقتي، ونسبة اللي اتقرا من الصفحة */}
      <div className="locbar">
        <button type="button" className="locpick" onClick={() => setNavOpen(true)} aria-expanded={navOpen}>
          <span className="locdot" aria-hidden="true" />
          <b>{current?.label ?? 'مبيعات النهاردة'}</b>
          <span className="loccount">
            {(visible.findIndex((section) => section.id === current?.id) + 1) || 1} / {visible.length}
          </span>
          <span className="caret">▾</span>
        </button>
        <span className="locprogress" aria-hidden="true">
          <span style={{ width: `${progress}%` }} />
        </span>
      </div>

      <main className="pagestack">
        <div className="ctxbar">
          <BranchBar
            branches={branches}
            value={branchId}
            onChange={setBranchId}
            onAddBranch={session?.kind === 'owner' ? () => setAddBranchOpen(true) : undefined}
            onRemoveBranch={session?.kind === 'owner' ? () => setRemoveBranchOpen(true) : undefined}
          />
          <div className="ctxrow">
            <DayNav
              date={date}
              latestDate={latestDate}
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
                setDate(latestDate || localDayKey())
              }}
              onOpen={() => setSheetOpen(true)}
            />
            {available.length > 1 ? (
              <CurrencySwitch options={currencyOptions} value={activeCurrency} onChange={setCurrency} />
            ) : null}
          </div>
        </div>

        <SyncBanner items={health} />
        <SyncTruth items={health} checks={syncChecks} />
        {syncNote ? <div className={`notice ${syncNote.tone === 'warn' ? 'warn' : 'info'}`}>{syncNote.text}</div> : null}
        {data.error ? <div className="notice warn">تعذر تحميل البيانات: {data.error}</div> : null}
        {data.loading && !data.day && date ? <div className="notice info">جارٍ تحميل البيانات…</div> : null}
        {!date && !data.daysLoaded ? <div className="notice info">جارٍ تحميل الأيام…</div> : null}
        {!date && data.daysLoaded ? (
          <div className="notice info">
            لسه مفيش يوم بيانات وصل من الفروع. أول ما فرع يرفع، الأرقام هتظهر هنا.
          </div>
        ) : null}

        <Section id="summary" title="مبيعات النهاردة" hint={dateHint}>
          {date ? <HomeScreen {...screenProps} /> : noDay}
        </Section>

        <Section id="branches" title="الفروع" hint={`${branches.length} فرع`}>
          <BranchesSection branches={branches} days={dayBranches} health={health} />
        </Section>

        <Section id="orders" title="الطلبات" hint={dateHint}>
          {date ? (
            <OrdersSection
              days={activeDays}
              currency={activeCurrency}
              branchLabel={branchLabel}
              loading={data.sections.days}
            />
          ) : (
            noDay
          )}
        </Section>

        <Section id="complaints" title="شكاوى العملاء" hint={complaintUnread ? `${complaintUnread} جديدة` : undefined}>
          <ComplaintsScreen />
        </Section>

        {!showExtras ? (
          <button type="button" className="moretoggle" onClick={() => setShowExtras(true)}>
            <span>أقسام إضافية</span>
            <i>المبيعات التفصيلية · التشغيل · المخزن · المصروفات · المرتجعات · التنبيهات · الإعدادات</i>
            <span className="caret">▾</span>
          </button>
        ) : null}

        {showExtras ? (
          <>
            <Section id="sales" title="المبيعات التفصيلية" hint={dateHint}>
              {date ? <SalesScreen {...screenProps} /> : noDay}
            </Section>

            <Section id="ops" title="التشغيل" hint="الحضور والدرج لليوم الحالي">
              {date ? <OpsScreen {...screenProps} /> : noDay}
            </Section>

            <Section id="inventory" title="المخزن" hint={branchLabel}>
              {date ? <InventoryScreen {...screenProps} /> : noDay}
            </Section>

            <Section id="expenses" title="المصروفات" hint={dateHint}>
              {date ? <ExpensesScreen {...screenProps} /> : noDay}
            </Section>

            <Section id="returns" title="المرتجعات والإلغاءات" hint={dateHint}>
              {date ? <ReturnsScreen {...screenProps} /> : noDay}
            </Section>

            <Section id="alerts" title="التنبيهات" hint={`${alertCount} تنبيه`}>
              {date ? <AlertsScreen {...screenProps} /> : noDay}
            </Section>

            <Section id="more" title="الإعدادات والحساب">
              <MoreScreen
                {...screenProps}
                onNavigate={(next) => jump(SECTION_OF[next] ?? 'more')}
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
            </Section>

            {isAdmin ? (
              <Section id="admin" title="صاحب النظام" hint="إدارة المنصة والأجهزة">
                <AdminScreen />
              </Section>
            ) : null}

            <button type="button" className="moretoggle hide" onClick={() => setShowExtras(false)}>
              <span>إخفاء الأقسام الإضافية</span>
              <span className="caret">▴</span>
            </button>
          </>
        ) : null}

        <footer className="page-foot">
          <span>EGSOFT · لوحة المالك</span>
          <span>{dataSource.meta.label}</span>
        </footer>
      </main>

      {navOpen ? (
        <div className="navsheet-backdrop" role="dialog" aria-modal="true" aria-label="أقسام اللوحة" onClick={() => setNavOpen(false)}>
          <div className="navsheet" onClick={(event) => event.stopPropagation()}>
            <div className="sheet-head">
              <h3>أقسام اللوحة</h3>
              <button type="button" className="iconbtn" onClick={() => setNavOpen(false)} aria-label="إغلاق">
                ×
              </button>
            </div>
            <div className="navlist">
              {visible.map((section) => (
                <button
                  key={section.id}
                  type="button"
                  className={`navrow ${activeSection === section.id ? 'on' : ''}`}
                  onClick={() => jump(section.id)}
                >
                  {section.label}
                </button>
              ))}
              {!showExtras ? (
                <button
                  type="button"
                  className="navrow more"
                  onClick={() => {
                    setShowExtras(true)
                    setNavOpen(false)
                  }}
                >
                  + أقسام إضافية
                </button>
              ) : null}
            </div>
          </div>
        </div>
      ) : null}

      {accountOpen ? (
        <div
          className="navsheet-backdrop"
          role="dialog"
          aria-modal="true"
          aria-label="الحساب"
          onClick={() => setAccountOpen(false)}
        >
          <div className="navsheet" onClick={(event) => event.stopPropagation()}>
            <div className="sheet-head">
              <h3>الحساب</h3>
              <button type="button" className="iconbtn" onClick={() => setAccountOpen(false)} aria-label="إغلاق">
                ×
              </button>
            </div>
            <div className="accountbox">
              <b>{account?.label || branchLabel}</b>
              <span>
                {account
                  ? account.kind === 'owner'
                    ? `اسم مستخدم · بيفتح ${account.branches} فرع`
                    : 'دخول بكود فرع'
                  : 'الحساب الحالي'}
              </span>
            </div>
            <div className="navlist">
              {dataSource.meta.isDemo ? (
                <p className="muted small">دي بيانات تجريبية، مفيش حساب متسجل هنا.</p>
              ) : (
                <>
                  <button
                    type="button"
                    className="sheet-primary"
                    onClick={() => {
                      setAccountOpen(false)
                      void signOut()
                    }}
                  >
                    <LogoutIcon size={16} />
                    <span>تسجيل الخروج</span>
                  </button>
                  <button
                    type="button"
                    className="navrow more"
                    onClick={() => {
                      setAccountOpen(false)
                      void signOut()
                    }}
                  >
                    الدخول بحساب مطعم تاني
                  </button>
                </>
              )}
            </div>
            <p className="muted small">
              الجلسة بتقفل لوحدها كمان أول ما تقفل التاب أو المتصفح.
            </p>
          </div>
        </div>
      ) : null}

      {addBranchOpen ? <AddBranchSheet onClose={() => setAddBranchOpen(false)} /> : null}

      {removeBranchOpen ? (
        <RemoveBranchSheet
          branches={branches}
          currentId={branchId}
          onClose={() => setRemoveBranchOpen(false)}
          onRemoved={onBranchRemoved}
        />
      ) : null}

      {sheetOpen ? (
        <DaySheet
          days={dayOptions}
          value={date}
          onSelect={(value) => {
            setDayPickedByUser(true)
            setDate(value)
          }}
          onClose={() => setSheetOpen(false)}
        />
      ) : null}
    </div>
  )
}
