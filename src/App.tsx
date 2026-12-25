import { FormEvent, useCallback, useEffect, useMemo, useState } from 'react'
import type { Session } from '@supabase/supabase-js'
import { Activity, AlertTriangle, ArrowDownLeft, ArrowUpRight, Banknote, CalendarDays, ChartNoAxesCombined, ChevronDown, Clock3, CreditCard, LayoutDashboard, LogOut, Package, RefreshCw, Search, ShoppingBag, Store, Users, Wallet } from 'lucide-react'
import { isSupabaseConfigured, supabase } from './lib/supabase'

type Page = 'home' | 'sales' | 'operations' | 'inventory' | 'more' | 'alerts' | 'returns' | 'menu' | 'expenses'
type AnyRow = Record<string, any>
type Day = { id: string; business_day_number: number; opened_at: string; closed_at: string | null; status: string }
type Data = {
  restaurant: AnyRow | null; branch: AnyRow | null; days: Day[]; orders: AnyRow[]; items: AnyRow[];
  payments: AnyRow[]; lowStock: AnyRow[]; attendance: AnyRow[]; employees: AnyRow[]; stockMoves: AnyRow[];
}
const emptyData: Data = { restaurant: null, branch: null, days: [], orders: [], items: [], payments: [], lowStock: [], attendance: [], employees: [], stockMoves: [] }
const cairoDate = (value: string | Date) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date(value))
const dateLabel = (value: string) => new Intl.DateTimeFormat('ar-EG', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'short', year: 'numeric' }).format(new Date(value.length===10 ? value+'T12:00:00' : value))
const timeLabel = (value: string) => new Intl.DateTimeFormat('ar-EG', { timeZone: 'Africa/Cairo', hour: '2-digit', minute: '2-digit' }).format(new Date(value))
const money = (value: number) => new Intl.NumberFormat('ar-EG', { maximumFractionDigits: 2 }).format(Number.isFinite(value) ? value : 0) + ' ج.م'
const number = (value: unknown) => Number(value || 0)
const paymentType = (value: string) => {
  const v = value.toLowerCase()
  if (v === 'cash' || v.includes('نقد')) return 'cash'
  if (['visa','card','credit_card','debit_card','bank_card'].includes(v) || v.includes('فيزا') || v.includes('بطاق')) return 'card'
  if (['wallet','vodafone_cash','vodafone','mobile_wallet'].includes(v) || v.includes('محفظ') || v.includes('فودافون')) return 'wallet'
  return 'other'
}
const activeOrder = (status: string) => !['cancelled','closed','completed','paid','delivered'].includes((status || '').toLowerCase())
const sum = (rows: AnyRow[], key: string) => rows.reduce((total, row) => total + number(row[key]), 0)

function Login() {
  const [users, setUsers] = useState<{username:string;display_name:string}[]>([])
  const [username, setUsername] = useState('')
  const [password, setPassword] = useState('')
  const [loading, setLoading] = useState(true)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  useEffect(() => {
    let alive = true
    const run = async () => {
      if (!supabase) { setError('إعدادات الاتصال غير مكتملة. راجع ملف .env'); setLoading(false); return }
      const { data, error: err } = await supabase.functions.invoke('login-users')
      if (!alive) return
      if (err) setError('تعذر تحميل قائمة المستخدمين من النظام.')
      else {
        const list = Array.isArray(data?.users) ? data.users : []
        setUsers(list)
        if (list.length) setUsername(list[0].username)
        else setError('لا توجد حسابات متاحة لتسجيل الدخول.')
      }
      setLoading(false)
    }
    void run()
    return () => { alive = false }
  }, [])
  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!supabase || !username || !password) return
    setBusy(true); setError('')
    const normalized = username.trim().toLowerCase()
    const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(normalized))
    const hash = Array.from(new Uint8Array(digest)).map(b => b.toString(16).padStart(2,'0')).join('').slice(0,40)
    const { error: authError } = await supabase.auth.signInWithPassword({ email: `u-${hash}@users.egsoft.local`, password })
    if (authError) setError(authError.message === 'Invalid login credentials' ? 'كلمة المرور غير صحيحة.' : authError.message)
    setBusy(false)
  }
  return <main className="login-screen" dir="rtl">
    <form className="login-card" onSubmit={submit}>
      <div className="brand-mark"><Store size={28}/></div>
      <span className="eyebrow">EGSOFT · OWNER</span>
      <h1>لوحة تحكم المالك</h1>
      <p>تابع نشاط مطعمك وراجع أيام التشغيل السابقة من مكان واحد.</p>
      {!isSupabaseConfigured && <div className="notice error">أضف رابط Supabase ومفتاح Publishable في ملف .env أولاً.</div>}
      <label>اسم المستخدم
        <select value={username} onChange={e=>setUsername(e.target.value)} disabled={loading || !users.length}>
          {loading && <option>جارٍ تحميل الحسابات...</option>}
          {users.map(u=><option key={u.username} value={u.username}>{u.display_name}</option>)}
        </select>
      </label>
      <label>كلمة المرور<input type="password" value={password} onChange={e=>setPassword(e.target.value)} autoComplete="current-password" placeholder="كلمة المرور" required /></label>
      {error && <div className="notice error">{error}</div>}
      <button className="primary-btn" disabled={busy || loading || !username || !isSupabaseConfigured}>{busy ? 'جارٍ تسجيل الدخول...' : 'تسجيل الدخول'}</button>
      <small>الدخول متاح لحسابات المالك المفعّلة فقط.</small>
    </form>
  </main>
}

function Metric({label,value,sub,icon:Icon,tone='normal'}:{label:string;value:string;sub?:string;icon:any;tone?:string}) {
  return <article className="metric-card">
    <div className={`metric-icon ${tone}`}><Icon size={19}/></div>
    <span className="metric-label">{label}</span>
    <strong className="metric-value">{value}</strong>
    {sub && <small>{sub}</small>}
  </article>
}
function Empty({text}:{text:string}) { return <div className="empty-state">{text}</div> }

export default function App() {
  const [session,setSession] = useState<Session|null>(null)
  const [authLoading,setAuthLoading] = useState(true)
  const [profileLoading,setProfileLoading] = useState(false)
  const [isOwner,setIsOwner] = useState(false)
  const [page,setPage] = useState<Page>('home')
  const [data,setData] = useState<Data>(emptyData)
  const [fromDate,setFromDate] = useState('')
  const [toDate,setToDate] = useState('')
  const [loading,setLoading] = useState(false)
  const [error,setError] = useState('')
  const [lastUpdated,setLastUpdated] = useState<Date|null>(null)
  const [moreOpen,setMoreOpen] = useState(false)

  useEffect(()=>{
    if (!supabase) { setAuthLoading(false); return }
    void supabase.auth.getSession().then(({data})=>{setSession(data.session);setAuthLoading(false)})
    const {data:{subscription}}=supabase.auth.onAuthStateChange((_event,next)=>{setSession(next);setAuthLoading(false);if(!next){setIsOwner(false);setData(emptyData)}})
    return ()=>subscription.unsubscribe()
  },[])

  useEffect(()=>{
    if (!supabase || !session) { setIsOwner(false); return }
    let alive=true
    setProfileLoading(true)
    void supabase.from('app_users').select('is_owner,is_active').eq('id',session.user.id).maybeSingle().then(({data:profile,error:profileError})=>{
      if (!alive) return
      if (profileError || !profile?.is_active || !profile?.is_owner) {
        setError(profileError ? 'تعذر التحقق من الحساب.' : 'لوحة المالك متاحة لحساب Owner مفعّل فقط.')
        setIsOwner(false); setProfileLoading(false)
        void supabase?.auth.signOut()
        return
      }
      setIsOwner(true);setProfileLoading(false)
    })
    return ()=>{alive=false}
  },[session?.user.id])

  const loadBase = useCallback(async()=>{
    if(!supabase || !session || !isOwner) return
    setLoading(true);setError('')
    const branchResult=await supabase.from('branches').select('id,name,restaurant_id').eq('is_active',true).limit(1).maybeSingle()
    if(branchResult.error || !branchResult.data){setError(branchResult.error?.message || 'لا يوجد فرع نشط في قاعدة البيانات.');setLoading(false);return}
    const [restaurantResult,daysResult]=await Promise.all([
      supabase.from('restaurants').select('id,name,logo_url,currency_code').eq('id',branchResult.data.restaurant_id).maybeSingle(),
      supabase.from('business_days').select('id,business_day_number,opened_at,closed_at,status').eq('branch_id',branchResult.data.id).order('opened_at',{ascending:false}).limit(500)
    ])
    if(restaurantResult.error || daysResult.error){setError((restaurantResult.error||daysResult.error)?.message||'تعذر تحميل بيانات المطعم.');setLoading(false);return}
    const days=(daysResult.data||[]) as Day[]
    setData(prev=>({...prev,restaurant:restaurantResult.data,branch:branchResult.data,days}))
    if(days.length && !fromDate && !toDate){const latest=cairoDate(days[0].opened_at);setFromDate(latest);setToDate(latest)}
    setLoading(false)
  },[session?.user.id,isOwner,fromDate,toDate])

  useEffect(()=>{void loadBase()},[loadBase])

  const loadRange=useCallback(async()=>{
    if(!supabase || !session || !isOwner || !data.branch || !data.days.length || !fromDate || !toDate) return
    if(fromDate>toDate){setError('تاريخ البداية يجب أن يكون قبل تاريخ النهاية.');return}
    const selectedDays=data.days.filter(day=>{const d=cairoDate(day.opened_at);return d>=fromDate && d<=toDate})
    const dayIds=selectedDays.map(d=>d.id)
    setLoading(true);setError('')
    if(!dayIds.length){setData(prev=>({...prev,orders:[],items:[],payments:[],attendance:[],employees:[]}));setLastUpdated(new Date());setLoading(false);return}
    const orderResult=await supabase.from('orders').select('id,business_day_id,order_number,invoice_number,order_type,table_id,customer_name,status,subtotal,discount,service_amount,tax_amount,total,paid_amount,created_at,cancel_reason,delivery_fee').in('business_day_id',dayIds).order('created_at',{ascending:false}).limit(3000)
    if(orderResult.error){setError('تعذر قراءة الطلبات: '+orderResult.error.message);setLoading(false);return}
    const orders=(orderResult.data||[]) as AnyRow[]
    const ids=orders.map(o=>o.id)
    const [itemResult,paymentResult,inventoryResult,movementResult,attendanceResult,employeeResult]=await Promise.all([
      ids.length?supabase.from('order_items').select('id,order_id,product_id,product_name,variant_name,quantity,unit_price,line_total').in('order_id',ids).limit(10000):Promise.resolve({data:[],error:null}),
      ids.length?supabase.from('order_payments').select('id,order_id,payment_method,amount,created_at').in('order_id',ids).limit(10000):Promise.resolve({data:[],error:null}),
      supabase.from('inventory_items').select('id,name,base_unit,reorder_level,is_active').eq('is_active',true).limit(2000),
      supabase.from('stock_movements').select('inventory_item_id,quantity_delta,created_at').limit(10000),
      supabase.from('employee_attendance').select('id,employee_id,work_date,check_in_at,check_out_at,status,late_minutes,actual_minutes').gte('work_date',fromDate).lte('work_date',toDate).limit(3000),
      supabase.from('employees').select('id,name,job_title,employee_type,is_active').eq('is_active',true).limit(1000)
    ])
    const failed=[itemResult,paymentResult,inventoryResult,movementResult,attendanceResult,employeeResult].find(x=>x.error)
    if(failed?.error){setError('تعذر تحميل تفاصيل لوحة المالك: '+failed.error.message);setLoading(false);return}
    setData(prev=>({...prev,orders,items:(itemResult.data||[]) as AnyRow[],payments:(paymentResult.data||[]) as AnyRow[],lowStock:(inventoryResult.data||[]) as AnyRow[],stockMoves:(movementResult.data||[]) as AnyRow[],attendance:(attendanceResult.data||[]) as AnyRow[],employees:(employeeResult.data||[]) as AnyRow[]}))
    setLastUpdated(new Date());setLoading(false)
  },[session?.user.id,isOwner,data.branch?.id,data.days,fromDate,toDate])

  useEffect(()=>{void loadRange()},[loadRange])

  const validOrders=useMemo(()=>data.orders.filter(o=>o.status!=='cancelled'),[data.orders])
  const cancelledOrders=useMemo(()=>data.orders.filter(o=>o.status==='cancelled'),[data.orders])
  const totalSales=sum(validOrders,'total')
  const validOrderIds=new Set(validOrders.map(o=>o.id))
  const validPayments=data.payments.filter(p=>validOrderIds.has(p.order_id)&&p.payment_method!=='driver_commission')
  const totalPaid=sum(validPayments,'amount')
  const orderCount=validOrders.length
  const average=orderCount?totalSales/orderCount:0
  const paymentTotals=useMemo(()=>validPayments.reduce((acc,p)=>{const kind=paymentType(String(p.payment_method||''));if(kind!=='other')acc[kind]+=number(p.amount);return acc},{cash:0,card:0,wallet:0}),[validPayments])
  const topItems=useMemo(()=>{
    const map=new Map<string,{name:string;qty:number;revenue:number}>()
    for(const item of data.items){if(!validOrderIds.has(item.order_id))continue;const name=String(item.product_name||'منتج غير معروف');const old=map.get(name)||{name,qty:0,revenue:0};old.qty+=number(item.quantity);old.revenue+=number(item.line_total);map.set(name,old)}
    return [...map.values()].sort((a,b)=>b.qty-a.qty).slice(0,7)
  },[data.items,validOrderIds])
  const stockSummary=useMemo<AnyRow[]>(()=>{
    const totals=new Map<string,number>()
    for(const move of data.stockMoves)totals.set(move.inventory_item_id,(totals.get(move.inventory_item_id)||0)+number(move.quantity_delta))
    return data.lowStock.map(item=>({...item,current:totals.get(item.id)||0})).filter(item=>item.current<=number(item.reorder_level)&&(number(item.reorder_level)>0||item.current<=0)).sort((a,b)=>a.current-b.current)
  },[data.lowStock,data.stockMoves])
  const openTables=new Set(validOrders.filter(o=>o.table_id&&activeOrder(String(o.status))).map(o=>o.table_id)).size
  const runningDelivery=validOrders.filter(o=>o.order_type==='delivery'&&activeOrder(String(o.status))).length
  const attendanceById=new Map(data.attendance.map(a=>[a.employee_id,a]))
  const present=data.attendance.filter(a=>a.check_in_at||['present','late'].includes(String(a.status))).length
  const late=data.attendance.filter(a=>number(a.late_minutes)>0)
  const trend=useMemo(()=>{
    const recent=data.days.filter(d=>cairoDate(d.opened_at)>=fromDate&&cairoDate(d.opened_at)<=toDate).slice(0,7).reverse()
    return recent.map(day=>({day,amount:sum(validOrders.filter(o=>o.business_day_id===day.id), 'total')}))
  },[data.days,validOrders,fromDate,toDate])
  const dayLabel=!fromDate||!toDate?'اختر الفترة':fromDate===toDate?dateLabel(fromDate):`من ${dateLabel(fromDate)} إلى ${dateLabel(toDate)}`
  const refresh=async()=>{await loadBase();await loadRange()}
  const logout=async()=>{await supabase?.auth.signOut()}

  if(authLoading||profileLoading)return <div className="loading-screen" dir="rtl">جارٍ التحقق من صلاحية حساب المالك...</div>
  if(!session || !isOwner)return <Login/>
  const nav=[{id:'home' as Page,label:'الرئيسية',icon:LayoutDashboard},{id:'sales' as Page,label:'المبيعات',icon:ChartNoAxesCombined},{id:'operations' as Page,label:'التشغيل',icon:Activity},{id:'inventory' as Page,label:'المخزن',icon:Package},{id:'more' as Page,label:'المزيد',icon:ChevronDown}]
  const pageTitle:Record<Page,string>={home:'نظرة عامة',sales:'المبيعات والطلبات',operations:'التشغيل والموظفون',inventory:'المخزن',more:'المزيد',alerts:'التنبيهات',returns:'المرتجعات والإلغاءات',menu:'المنيو والأسعار',expenses:'المصروفات'}
  const maxTrend=Math.max(1,...trend.map(x=>x.amount))
  return <div className="app" dir="rtl">
    <aside className="sidebar">
      <div className="side-brand"><div className="brand-mark"><Store size={23}/></div><div><b>EGSOFT</b><small>OWNER DASHBOARD</small></div></div>
      <div className="side-restaurant">{data.restaurant?.name||'مطعمك'}<small>{data.branch?.name||'الفرع'}</small></div>
      <nav>{nav.map(item=><button key={item.id} className={page===item.id?'active':''} onClick={()=>setPage(item.id)}><item.icon size={18}/><span>{item.label}</span></button>)}
        {page==='more'&&<div className="subnav">{([{id:'alerts',label:'التنبيهات'},{id:'returns',label:'المرتجعات والإلغاءات'},{id:'menu',label:'المنيو والأسعار'},{id:'expenses',label:'المصروفات'}] as {id:Page;label:string}[]).map(x=><button key={x.id} className={page===x.id?'active':''} onClick={()=>setPage(x.id)}>{x.label}</button>)}</div>}
      </nav>
      <div className="sidebar-bottom"><span className="read-only"><span/> قراءة فقط</span><button className="logout" onClick={logout}><LogOut size={17}/> تسجيل الخروج</button></div>
    </aside>
    <main className="main">
      <header className="topbar"><div><span className="eyebrow">EGSOFT / OWNER</span><h1>{pageTitle[page]}</h1></div><div className="top-actions"><span className="live-dot">متصل بقاعدة البيانات</span><button className="icon-btn" onClick={refresh} title="تحديث البيانات"><RefreshCw size={17}/></button><button className="user-chip" onClick={logout}>المالك <LogOut size={15}/></button></div></header>
      <section className="content">
        <div className="period-bar">
          <div className="period-title"><CalendarDays size={18}/><div><b>الفترة المحددة</b><small>{dayLabel}</small></div></div>
          <label>من <input type="date" value={fromDate} onChange={e=>setFromDate(e.target.value)}/></label>
          <label>إلى <input type="date" value={toDate} onChange={e=>setToDate(e.target.value)}/></label>
          <button className="secondary-btn" onClick={loadRange}><Search size={16}/> عرض الفترة</button>
          {lastUpdated&&<small className="updated">آخر تحديث {timeLabel(lastUpdated.toISOString())}</small>}
        </div>
        {error&&<div className="notice error"><AlertTriangle size={17}/>{error}</div>}
        {loading&&<div className="loading-strip"><span/> جارٍ تحميل البيانات الفعلية...</div>}
        {page==='home'&&<>
          <div className="section-heading"><div><h2>ملخص الأداء</h2><p>الأرقام المعروضة مستخرجة من قاعدة EGSOFT مباشرة.</p></div><span className="period-chip">{dayLabel}</span></div>
          <div className="metrics-grid">
            <Metric label="إجمالي المبيعات" value={money(totalSales)} sub={`${orderCount} طلب غير ملغي`} icon={Wallet} tone="green"/>
            <Metric label="عدد الطلبات" value={new Intl.NumberFormat('ar-EG').format(orderCount)} sub={`متوسط الطلب ${money(average)}`} icon={ShoppingBag}/>
            <Metric label="المدفوعات المسجلة" value={money(totalPaid)} sub="حسب سجلات التحصيل" icon={Banknote}/>
            <Metric label="الطلبات الملغاة" value={String(cancelledOrders.length)} sub="ضمن الفترة المحددة" icon={AlertTriangle} tone="orange"/>
          </div>
          <div className="dashboard-grid">
            <section className="panel trend-panel"><div className="panel-head"><div><h3>المبيعات حسب يوم التشغيل</h3><p>آخر أيام التشغيل داخل الفترة</p></div><ChartNoAxesCombined size={19}/></div>
              {trend.length?<div className="bars">{trend.map(x=><div className="bar-col" key={x.day.id}><b>{money(x.amount)}</b><div className="bar-track"><i style={{height:`${Math.max(4,x.amount/maxTrend*100)}%`}}/></div><small>يوم {x.day.business_day_number}</small></div>)}</div>:<Empty text="لا توجد أيام تشغيل مسجلة في الفترة."/>}
            </section>
            <section className="panel"><div className="panel-head"><div><h3>طرق الدفع</h3><p>توزيع المبالغ المسجلة</p></div><CreditCard size={19}/></div>
              <div className="payment-list">{([{key:'cash',label:'نقدي',icon:Banknote},{key:'card',label:'بطاقة',icon:CreditCard},{key:'wallet',label:'محفظة',icon:Wallet}] as const).map(p=>{const amount=paymentTotals[p.key];const pct=totalPaid?amount/totalPaid*100:0;return <div className="payment-row" key={p.key}><div className="payment-name"><p.icon size={17}/><span>{p.label}</span></div><b>{money(amount)}</b><div className="progress"><i style={{width:`${pct}%`}}/></div><small>{pct.toFixed(1)}%</small></div>})}</div>
            </section>
            <section className="panel"><div className="panel-head"><div><h3>الأكثر مبيعًا</h3><p>حسب الكمية خلال الفترة</p></div><ShoppingBag size={19}/></div>
              {topItems.length?<div className="rank-list">{topItems.slice(0,5).map((x,i)=><div className="rank-row" key={x.name}><span className="rank-num">{i+1}</span><span className="rank-name">{x.name}</span><b>{new Intl.NumberFormat('ar-EG').format(x.qty)}</b><small>{money(x.revenue)}</small></div>)}</div>:<Empty text="لا توجد أصناف مباعة في الفترة."/>}
            </section>
            <section className="panel"><div className="panel-head"><div><h3>حالة التشغيل الآن</h3><p>من الطلبات المفتوحة المسجلة</p></div><Activity size={19}/></div>
              <div className="ops-stats"><div><Store size={18}/><b>{openTables}</b><span>طاولات عليها طلبات نشطة</span></div><div><ShoppingBag size={18}/><b>{runningDelivery}</b><span>طلبات دليفري نشطة</span></div><div><Users size={18}/><b>{present}</b><span>حضور مسجل ضمن الفترة</span></div></div>
            </section>
          </div>
          <section className="panel table-panel"><div className="panel-head"><div><h3>أحدث الطلبات</h3><p>آخر الطلبات ضمن الفترة المحددة</p></div><button className="text-btn" onClick={()=>setPage('sales')}>عرض الكل <ArrowUpRight size={15}/></button></div><OrdersTable orders={data.orders.slice(0,8)}/></section>
        </>}
        {page==='sales'&&<><div className="metrics-grid"><Metric label="المبيعات" value={money(totalSales)} icon={Wallet}/><Metric label="الطلبات" value={String(orderCount)} icon={ShoppingBag}/><Metric label="متوسط الطلب" value={money(average)} icon={ChartNoAxesCombined}/><Metric label="المبالغ المحصلة" value={money(totalPaid)} icon={Banknote}/></div><section className="panel table-panel"><div className="panel-head"><div><h3>سجل الطلبات</h3><p>يشمل الطلبات الملغاة لتمييزها</p></div></div><OrdersTable orders={data.orders}/></section></>}
        {page==='operations'&&<div className="dashboard-grid"><section className="panel"><div className="panel-head"><div><h3>الحضور والانصراف</h3><p>سجلات الموظفين في الفترة المختارة</p></div><Users size={19}/></div>{data.attendance.length?<div className="simple-list">{data.attendance.map(a=>{const emp=data.employees.find(e=>e.id===a.employee_id);return <div className="simple-row" key={a.id}><div><b>{emp?.name||'موظف'}</b><small>{emp?.job_title||'—'} · {a.work_date}</small></div><span>{a.check_in_at?timeLabel(a.check_in_at):'—'} / {a.check_out_at?timeLabel(a.check_out_at):'لم ينصرف'}</span>{number(a.late_minutes)>0&&<em className="warning-text">متأخر {a.late_minutes} د</em>}</div>})}</div>:<Empty text="لا توجد سجلات حضور في الفترة المحددة."/>}</section><section className="panel"><div className="panel-head"><div><h3>مؤشرات التشغيل</h3><p>حسب البيانات المسجلة</p></div><Activity size={19}/></div><div className="ops-stats"><div><Store/><b>{openTables}</b><span>طاولات نشطة</span></div><div><ShoppingBag/><b>{runningDelivery}</b><span>دليفري نشط</span></div><div><Clock3/><b>{late.length}</b><span>حالات تأخير مسجلة</span></div></div></section></div>}
        {page==='inventory'&&<section className="panel table-panel"><div className="panel-head"><div><h3>الأصناف عند حد إعادة الطلب أو أقل</h3><p>الرصيد محسوب من مجموع حركات المخزون المسجلة.</p></div><Package size={19}/></div>{stockSummary.length?<div className="inventory-list">{stockSummary.map(item=><div className="inventory-row" key={item.id}><div><b>{item.name}</b><small>حد إعادة الطلب: {item.reorder_level} {item.base_unit}</small></div><strong className={item.current<0?'danger-text':'warning-text'}>{item.current} {item.base_unit}</strong></div>)}</div>:<Empty text="لا توجد أصناف أقل من حد إعادة الطلب في البيانات الحالية."/>}</section>}
        {page==='alerts'&&<div className="dashboard-grid"><section className="panel"><div className="panel-head"><h3>تنبيهات المخزن</h3><AlertTriangle size={19}/></div>{stockSummary.length?stockSummary.map(x=><div className="alert-row" key={x.id}><AlertTriangle size={17}/><span>{x.name}: الرصيد {x.current} والحد {x.reorder_level} {x.base_unit}</span></div>):<Empty text="لا توجد تنبيهات مخزون حالياً."/>}</section><section className="panel"><div className="panel-head"><h3>طلبات ملغاة</h3><AlertTriangle size={19}/></div>{cancelledOrders.length?cancelledOrders.slice(0,20).map(o=><div className="alert-row" key={o.id}><AlertTriangle size={17}/><span>طلب #{o.order_number||o.invoice_number||'—'} · {money(number(o.total))} · {o.cancel_reason||'بدون سبب مسجل'}</span></div>):<Empty text="لا توجد طلبات ملغاة في الفترة."/>}</section></div>}
        {page==='returns'&&<section className="panel"><div className="panel-head"><div><h3>المرتجعات والإلغاءات</h3><p>قاعدة البيانات الحالية تحتوي على سجل إلغاء الطلبات، ولا يظهر فيها جدول مستقل للمرتجعات.</p></div><ArrowDownLeft size={19}/></div><div className="notice warning">لا توجد بيانات مرتجعات مستقلة يمكن عرضها دون تخمين. القائمة التالية للإلغاءات فقط.</div><OrdersTable orders={cancelledOrders}/></section>}
        {page==='menu'&&<section className="panel"><div className="panel-head"><div><h3>الأصناف الأكثر مبيعًا</h3><p>الأسعار هنا من سعر البيع المحفوظ داخل بند الطلب؛ تكلفة الوصفة وهامش الربح غير متاحين في مصدر آمن مكتمل.</p></div><ShoppingBag size={19}/></div>{topItems.length?<div className="rank-list">{topItems.map((x,i)=><div className="rank-row" key={x.name}><span className="rank-num">{i+1}</span><span className="rank-name">{x.name}</span><b>{x.qty} وحدة</b><small>{money(x.revenue)}</small></div>)}</div>:<Empty text="لا توجد مبيعات أصناف في الفترة المحددة."/>}</section>}
        {page==='expenses'&&<section className="panel"><div className="panel-head"><h3>المصروفات وصافي الربح</h3><Wallet size={19}/></div><div className="notice warning">لم يظهر في قاعدة البيانات الحالية جدول مصروفات مستقل أو مصدر موثوق لتكلفة المبيعات. لذلك لن أعرض صافي ربح أو مصروفات بأرقام افتراضية.</div><p className="muted">يمكن عرض المبيعات الفعلية من صفحة المبيعات، أما صافي الربح فيحتاج مصدر مصروفات وتكلفة أصناف معتمدًا.</p></section>}
        {page==='more'&&<div className="more-grid">{([{id:'alerts' as Page,label:'التنبيهات',desc:'نواقص المخزون والطلبات الملغاة',icon:AlertTriangle},{id:'returns' as Page,label:'المرتجعات والإلغاءات',desc:'مراجعة الطلبات الملغاة',icon:ArrowDownLeft},{id:'menu' as Page,label:'المنيو والأسعار',desc:'الأصناف الأكثر مبيعًا',icon:ShoppingBag},{id:'expenses' as Page,label:'المصروفات',desc:'حالة بيانات المصروفات',icon:Wallet}] ).map(x=><button className="more-card" key={x.id} onClick={()=>setPage(x.id)}><x.icon size={22}/><b>{x.label}</b><small>{x.desc}</small></button>)}</div>}
        <footer className="page-footer"><span>EGSOFT Owner Dashboard</span><span>بيانات مباشرة · وضع القراءة فقط</span></footer>
      </section>
    </main>
    <nav className="mobile-nav">{nav.map(item=><button key={item.id} className={page===item.id?'active':''} onClick={()=>setPage(item.id)}><item.icon size={19}/><small>{item.label}</small></button>)}</nav>
  </div>
}

function OrdersTable({orders}:{orders:AnyRow[]}) {
  if(!orders.length)return <Empty text="لا توجد طلبات مسجلة في الفترة المحددة."/>
  return <div className="table-scroll"><table><thead><tr><th>رقم الطلب</th><th>النوع</th><th>الحالة</th><th>الإجمالي</th><th>الوقت</th><th>ملاحظة الإلغاء</th></tr></thead><tbody>{orders.map(o=><tr key={o.id}><td>#{o.order_number||o.invoice_number||'—'}</td><td>{o.order_type==='dine_in'?'صالة':o.order_type==='takeaway'?'تيك أواي':o.order_type==='delivery'?'دليفري':o.order_type}</td><td><span className={o.status==='cancelled'?'status cancelled':'status'}>{o.status==='cancelled'?'ملغي':o.status||'—'}</span></td><td>{money(number(o.total))}</td><td>{timeLabel(o.created_at)}</td><td>{o.cancel_reason||'—'}</td></tr>)}</tbody></table></div>
}
