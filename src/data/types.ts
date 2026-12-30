// أنواع البيانات المشتركة بين الشاشات ومصدر البيانات.
// أي مصدر بيانات (البيانات التجريبية الآن، Supabase بعدين) لازم يلتزم بالأنواع دي،
// وبالتالي الشاشات ما بتعرفش منين البيانات جاية.

// أي كود عملة بييجي من الفرع: المثبّت بقى فيه خانة كتابة، مش اختيار بين EGP و SAR.
// الأكواد اللي نعرفها ليها رمز عربي، وأي كود تاني بيتعرض زي ما هو من غير ما يبان undefined.
export type CurrencyCode = 'EGP' | 'SAR' | (string & {})

export interface Branch {
  id: string
  name: string
  city: string
  currency: CurrencyCode
  isOpen: boolean
  opensAt: string
  closesAt: string
  /** آخر مرة تطبيق الفرع رفع بيانات (null = عمره ما رفع) */
  lastSeenAt: string | null
  /** الفرع اتسلّم لجهاز تاني ومابقاش شغال (null = شغال) */
  handedOverAt?: string | null
}

export interface BusinessDay {
  id: string
  branchId: string
  number: number
  /** تاريخ اليوم التشغيلي بصيغة YYYY-MM-DD */
  date: string
  openedAt: string
  closedAt: string | null
  status: 'open' | 'closed'
}

export type PaymentMethod = 'cash' | 'card' | 'wallet'

export interface PaymentSplit {
  method: PaymentMethod
  amount: number
}

export interface SoldItem {
  /** product_id من التطبيق. التجميع بيه هو، مش بالاسم: الأسماء ممكن تتكرر أو تتغيّر */
  id: string
  name: string
  category: string
  quantity: number
  revenue: number
  /**
   * وحدة الكمية زي ما التطبيق بيبعتها: «دقيقة» لشرائح الواي فاي، «قطعة» لأي حاجة تانية.
   * فاضية = التطبيق ما بعتهاش، واللوجو بيكتب «مرة» زي الأول.
   */
  unit?: string
}

export interface ExpenseLine {
  category: string
  amount: number
  note?: string
}

export interface ReturnRecord {
  id: string
  kind: 'cancel' | 'refund'
  reference: string
  amount: number
  reason: string
  by: string
  at: string
  /** الفرع اللي الحالة دي حصلت فيه. بيتحدد وقت التجميع عشان الأوردر يتطلب من جهازه. */
  branchId?: string
  /** يوم التشغيل بصيغة YYYY-MM-DD. جزء من مفتاح الأوردر على جهاز الفرع. */
  date?: string
}

export type OrderKind = 'dine_in' | 'takeaway' | 'delivery'

export interface OrderRow {
  id: string
  number: string
  kind: OrderKind
  table: string | null
  total: number
  status: 'paid' | 'open' | 'cancelled'
  at: string
}

export interface Drawer {
  expected: number
  counted: number
  openedAt: string
  /** وقت القفل، وnull لو الدرج لسه مفتوح */
  closedAt?: string | null
  isClosed?: boolean
}

/** أرقام فرع واحد في يوم واحد. كل الأرقام بعملة الفرع نفسها. */
export interface BranchDay {
  branchId: string
  branchName: string
  currency: CurrencyCode
  date: string
  /** المسجّل: قيمة كل الفواتير المسجلة، بما فيها اللي لسه مفتوحة */
  sales: number
  /** المحصّل: اللي اتقبض فعلًا (كاش + فيزا + محفظة). null = التطبيق لسه بيبعتش الرقم ده */
  collected: number | null
  /** عمولة الدليفري على نفس الطلبات. null = مش مبعوتة */
  deliveryCommission: number | null
  orders: number
  cancelledOrders: number
  cancelledAmount: number
  averageOrder: number
  payments: PaymentSplit[]
  items: SoldItem[]
  expenses: ExpenseLine[]
  expenseTotal: number
  /** إجمالي الخصومات اللي الفرع بعتها مع الرفع الساعي. null = الحقل مش مبعوت خالص */
  discounts: number | null
  openTables: number
  runningDelivery: number
  previousSales: number | null
  returns: ReturnRecord[]
  /** توزيع اليوم على الساعات: عدد الطلبات وقيمتها في كل ساعة فيها حركة */
  hours: HourPoint[]
  recentOrders: OrderRow[]
  drawer: Drawer | null
  /**
   * مشتريات اليوم. null = مفيش صف مشتريات لليوم ده (يا لسه ما اترفعش، يا اليوم اتشال
   * بقاعدة المساحة والاحتفاظ) — الشاشة بتقول «البيانات غير متاحة» مش بتعرض صفر.
   */
  purchases: PurchasesSummary | null
}

/** ساعة واحدة من اليوم: التسمية جاهزة للعرض، والطلبات والقيمة أرقام. */
export interface HourPoint {
  label: string
  orders: number
  sales: number
}

/** مشتريات يوم واحد لفرع واحد. null = مفيش صف للمشتريات اليوم ده على الموقع. */
export interface PurchasesSummary {
  /** مجموع مشتريات الخامات (بتحرّك المخزن في المحل) */
  raw: number
  /** مجموع المشتريات اللي مش خامات (مصروف بس) */
  other: number
  total: number
  /** عدد بنود المشتريات المسجلة */
  lines: number
  /** المشتريات اللي اتدفعت من درج الكاشير — null = الفرع ما بعتش العلم ده لسه */
  cashTotal: number | null
  /** آخر مرة الفرع رفع مشتريات — null = مش مبعوتة */
  updatedAt: string | null
}

export interface DayData {
  date: string
  branches: BranchDay[]
}

export interface TrendPoint {
  date: string
  branchId: string
  currency: CurrencyCode
  sales: number
}

export interface StaffShift {
  id: string
  name: string
  role: string
  checkedIn: boolean
  checkInAt: string | null
  /** وقت الخروج. null وهو لسه جوه، أو لو الفرع ما بعتوش */
  checkOutAt: string | null
  /** present / late / absent زي ما التطبيق بيبعتها. فاضي = مش مبعوتة */
  status: string
  lateMinutes: number
}

export interface BranchOps {
  branchId: string
  branchName: string
  currency: CurrencyCode
  date: string
  isOpen: boolean
  opensAt: string
  closesAt: string
  drawer: Drawer | null
  staff: StaffShift[]
  /** التاريخ الميلادي الحقيقي اللي الحضور بيتسجل تحته — مش يوم التشغيل */
  calendarDate: string
}

export interface InventoryRow {
  id: string
  branchId: string
  branchName: string
  currency: CurrencyCode
  name: string
  quantity: number
  unit: string
  reorderLevel: number
}

export interface SyncRequestResult {
  /** عدد الفروع اللي اتطلب منها ترفع */
  requested: number
  /** المصدر ده بيدعم طلب الرفع أصلًا؟ */
  supported: boolean
}

export interface SourceMeta {
  label: string
  isDemo: boolean
  note: string
  /** هل المصدر بيرجّع صف لكل طلب؟ لو لأ، قايمة الطلبات بتختفي من شاشة المبيعات. */
  hasOrderRows: boolean
}

/**
 * عقد مصدر البيانات. الشاشات بتقرأ من هنا وبس.
 * لما تيجي جداول الرفع كل ساعة، اتعمل ملف source تاني بنفس الواجهة
 * وغيّره في src/data/index.ts.
 */
export interface DashboardSource {
  meta: SourceMeta
  loadBranches(): Promise<Branch[]>
  loadDays(branchIds: string[]): Promise<BusinessDay[]>
  loadDay(branchIds: string[], date: string): Promise<DayData>
  loadTrend(branchIds: string[], endDate: string, days: number): Promise<TrendPoint[]>
  loadTodayOps(branchIds: string[]): Promise<BranchOps[]>
  loadInventory(branchIds: string[]): Promise<InventoryRow[]>
  /** يطلب من تطبيقات الفروع ترفع حالًا. المصدر التجريبي مش بيدعمها. */
  requestSync(branchIds: string[]): Promise<SyncRequestResult>
}
