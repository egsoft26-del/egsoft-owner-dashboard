import { dayTotals, mergeExpenses, mergeReturns } from '../lib/aggregate'
import { currencySymbol, formatAmount, formatMoney, shortDayLabel, timeLabel } from '../lib/format'
import { useEffect, useState, type FormEvent } from 'react'
import { Card, CardHead, Empty, MoreRow } from '../components/ui'
import { supabase } from '../lib/supabase'
import { AlertIcon, BagIcon, BoxIcon, MailIcon, WalletIcon } from '../components/icons'
import { MenuCard } from './MenuCard'
import { TablesCard } from './TablesCard'
import { RestaurantCard } from '../components/RestaurantCard'
import type { Branch } from '../data/types'
import type { Route } from '../components/ui'
import type { ScreenProps } from './shared'

interface MoreProps extends ScreenProps {
  onNavigate: (route: Route) => void
  alertCount: number
  complaintCount: number
  sourceLabel: string
  sourceNote: string
  branches: Branch[]
  onSignOut?: () => void
  isDemo: boolean
  isAdmin?: boolean
  /** جلسة الموقع: اسم مستخدم بيفتح كل فروعه، أو كود فرع بيفتح فرعه */
  account?: {
    kind: 'owner' | 'branch'
    label: string
    branches: number
    expiresAt: string
    shopCode?: string
    shopName?: string
    email?: string
  } | null
}

/** آخر مرة جهاز الفرع رفع بيانات — الوقت نفسه، مش تقدير. */
function lastSyncLabel(branch: Branch): string {
  if (branch.handedOverAt) return 'اتسلّم لجهاز تاني'
  if (!branch.lastSeenAt) return 'لسه ما رفعش'
  return `آخر رفع ${shortDayLabel(branch.lastSeenAt)} · ${timeLabel(branch.lastSeenAt)}`
}

export function MoreScreen(props: MoreProps) {
  const totals = dayTotals(props.days)
  const returns = mergeReturns(props.days)
  const expenses = mergeExpenses(props.days).reduce((sum, line) => sum + line.amount, 0)
  const lowStock = props.inventory.filter(
    (row) => row.currency === props.currency && row.quantity < row.reorderLevel
  ).length

  return (
    <div className="stack">
      <Card>
        <MoreRow
          icon={<MailIcon size={16} />}
          label="شكاوى العملاء"
          value={props.complaintCount ? `${props.complaintCount} شكوى جديدة` : 'مفيش شكاوى جديدة'}
          onClick={() => props.onNavigate('complaints')}
        />
        <MoreRow
          icon={<AlertIcon size={16} />}
          label="التنبيهات"
          value={`${props.alertCount} تنبيه`}
          onClick={() => props.onNavigate('alerts')}
        />
        <MoreRow
          icon={<WalletIcon size={16} />}
          label="المصروفات"
          value={formatMoney(expenses, props.currency)}
          onClick={() => props.onNavigate('expenses')}
        />
        <MoreRow
          icon={<BagIcon size={16} />}
          label="المرتجعات والإلغاءات"
          value={`${formatAmount(returns.length)} حالة · ${formatMoney(
            returns.reduce((sum, record) => sum + record.amount, 0),
            props.currency
          )}`}
          onClick={() => props.onNavigate('returns')}
        />
        <MoreRow
          icon={<BoxIcon size={16} />}
          label="المخزن"
          value={`${lowStock} صنف تحت حد الطلب`}
          onClick={() => props.onNavigate('inventory')}
        />
      </Card>

      <Card>
        <CardHead title="الفروع" tag={`${props.branches.length} فرع`} />
        {!props.branches.length ? (
          <Empty text="مفيش فروع على المتجر لسه. أول ما جهاز فرع يشتغل بكود المتجر هيظهر هنا لوحده." />
        ) : (
          props.branches.map((branch) => (
            <div className="branchrow" key={branch.id}>
              <div className="br-name">
                {branch.name}
                <span className="br-city">{branch.city}</span>
              </div>
              <div className="br-fig">
                <b>{currencySymbol(branch.currency)}</b>
                <span>{lastSyncLabel(branch)}</span>
              </div>
            </div>
          ))
        )}
        <p className="muted small">
          {props.account?.kind === 'owner'
            ? 'كل فرع تحت كود المطعم ده بيظهر هنا لوحده، من غير ما تضيفه. اللي مكتوب جنب كل فرع هو آخر مرة جهازه رفع بيانات.'
            : 'كل فروع المتجر بتظهر هنا لوحدها، فرع واحد أو عشرين. اللي مكتوب جنب كل فرع هو آخر مرة جهازه رفع بيانات.'}
        </p>
      </Card>

      {!props.isDemo && props.isAdmin ? (
        <Card>
          <MoreRow
            icon={<BagIcon size={16} />}
            label="صفحة صاحب النظام"
            value="إدارة المنصة والأجهزة"
            onClick={() => props.onNavigate('admin')}
          />
        </Card>
      ) : null}

      {!props.isDemo ? <MenuCard /> : null}

      {!props.isDemo ? <TablesCard branches={props.branches} /> : null}

      {!props.isDemo && props.account?.kind === 'owner' ? (
        <RestaurantCard
          shopCode={props.account.shopCode}
          shopName={props.account.shopName}
          branches={props.account.branches}
        />
      ) : null}

      {props.account ? (
        <Card>
          <CardHead
            title="الحساب"
            tag={props.account.kind === 'owner' ? 'اسم مستخدم' : 'كود فرع'}
          />
          <div className="kv">
            <span>{props.account.kind === 'owner' ? 'اسم المستخدم' : 'الفرع'}</span>
            <b dir="ltr">{props.account.label}</b>
          </div>
          <div className="kv">
            <span>
              {props.account.kind === 'owner' ? 'الفروع اللي بتفتح مع الحساب' : 'الفرع اللي بيفتح مع الكود'}
            </span>
            <b>{formatAmount(props.account.branches)} فرع</b>
          </div>
          <div className="kv">
            <span>الجلسة بتنتهي</span>
            <b>
              {shortDayLabel(props.account.expiresAt)} · {timeLabel(props.account.expiresAt)}
            </b>
          </div>
          <p className="muted small">
            {props.account.kind === 'owner'
              ? 'أي فرع تحت كود المطعم ده هيظهر هنا لوحده. كلمة السر بتتغير من «نسيت كلمة السر» في شاشة الدخول، أو من إعدادات جهاز الفرع.'
              : 'الدخول بكود الفرع بيفتح الفرع ده بس. عايز كل فروعك مع بعض؟ ادخل بكود المطعم أو باسم المستخدم بدل الكود.'}
          </p>
        </Card>
      ) : null}

      {!props.isDemo && !props.account ? <AccountCard /> : null}

      {props.onSignOut ? (
        <Card>
          <MoreRow
            icon={<AlertIcon size={16} />}
            label="تسجيل الخروج"
            value="إنهاء الجلسة على الجهاز ده"
            onClick={props.onSignOut}
          />
        </Card>
      ) : null}

      <Card>
        <CardHead title="مصدر البيانات" tag={props.sourceLabel} />
        <p className="muted">{props.sourceNote}</p>
        <div className="kv">
          <span>مبيعات اليوم المختار</span>
          <b>{formatMoney(totals.sales, props.currency)}</b>
        </div>
        <div className="kv">
          <span>مصروفات اليوم المختار</span>
          <b>{formatMoney(expenses, props.currency)}</b>
        </div>
      </Card>
    </div>
  )
}


function AccountCard() {
  const [fullName, setFullName] = useState('')
  const [mobile, setMobile] = useState('')
  const [address, setAddress] = useState('')
  const [email, setEmail] = useState('')
  const [newEmail, setNewEmail] = useState('')
  const [newPassword, setNewPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [note, setNote] = useState<{ tone: 'info' | 'warn'; text: string } | null>(null)
  const [loaded, setLoaded] = useState(false)

  useEffect(() => {
    if (!supabase) return
    void supabase.auth.getUser().then(({ data }) => {
      setEmail(data.user?.email ?? '')
      if (!data.user) return
      void supabase
        ?.from('owner_profiles')
        .select('full_name,mobile,address')
        .eq('user_id', data.user.id)
        .maybeSingle()
        .then(({ data: profile }) => {
          setFullName(String(profile?.full_name ?? ''))
          setMobile(String(profile?.mobile ?? ''))
          setAddress(String(profile?.address ?? ''))
          setLoaded(true)
        })
    })
  }, [])

  const saveProfile = async (event: FormEvent) => {
    event.preventDefault()
    if (!supabase) return
    setBusy(true)
    setNote(null)
    const { data: userData } = await supabase.auth.getUser()
    const userId = userData.user?.id
    if (!userId) {
      setNote({ tone: 'warn', text: 'الجلسة انتهت، سجّل دخول تاني.' })
      setBusy(false)
      return
    }
    const { error } = await supabase.from('owner_profiles').upsert(
      {
        user_id: userId,
        full_name: fullName.trim(),
        mobile: mobile.trim(),
        address: address.trim(),
        updated_at: new Date().toISOString()
      },
      { onConflict: 'user_id' }
    )
    setNote(error ? { tone: 'warn', text: error.message } : { tone: 'info', text: 'البيانات اتحفظت.' })
    setBusy(false)
  }

  const changeEmail = async () => {
    if (!supabase || !newEmail.trim()) return
    setBusy(true)
    setNote(null)
    const { error } = await supabase.auth.updateUser({ email: newEmail.trim() })
    setNote(
      error
        ? { tone: 'warn', text: error.message }
        : {
            tone: 'info',
            text: 'بعتنالك لينك تأكيد على الإيميل الجديد والقديم. الإيميل ما بيتغيّرش غير لما تأكد.'
          }
    )
    setNewEmail('')
    setBusy(false)
  }

  const changePassword = async () => {
    if (!supabase || newPassword.length < 8) return
    setBusy(true)
    setNote(null)
    const { error } = await supabase.auth.updateUser({ password: newPassword })
    setNote(
      error
        ? { tone: 'warn', text: error.message }
        : { tone: 'info', text: 'كلمة السر اتغيرت. الجلسات التانية على أجهزة تانية هتفضل مفتوحة لحد ما تقفلها.' }
    )
    setNewPassword('')
    setBusy(false)
  }

  return (
    <Card>
      <CardHead title="حسابي" tag={email || '—'} />
      {!loaded ? <p className="muted">جارٍ التحميل…</p> : null}
      <form onSubmit={saveProfile}>
        <label className="field">
          الاسم
          <input value={fullName} onChange={(event) => setFullName(event.target.value)} />
        </label>
        <label className="field">
          الموبايل
          <input value={mobile} onChange={(event) => setMobile(event.target.value)} inputMode="tel" />
        </label>
        <label className="field">
          العنوان
          <input value={address} onChange={(event) => setAddress(event.target.value)} />
        </label>
        <button className="primary-btn" type="submit" disabled={busy}>
          حفظ البيانات
        </button>
      </form>

      <div className="divider">تغيير الإيميل</div>
      <div className="rowline">
        <input
          className="inlineinput"
          value={newEmail}
          onChange={(event) => setNewEmail(event.target.value)}
          placeholder="الإيميل الجديد"
          type="email"
        />
        <button type="button" className="secondarybtn" onClick={() => void changeEmail()} disabled={busy || !newEmail}>
          تغيير
        </button>
      </div>

      <div className="divider">تغيير كلمة السر</div>
      <div className="rowline">
        <input
          className="inlineinput"
          value={newPassword}
          onChange={(event) => setNewPassword(event.target.value)}
          placeholder="كلمة سر جديدة (8 حروف على الأقل)"
          type="password"
          autoComplete="new-password"
        />
        <button
          type="button"
          className="secondarybtn"
          onClick={() => void changePassword()}
          disabled={busy || newPassword.length < 8}
        >
          تغيير
        </button>
      </div>

      {note ? <div className={`notice ${note.tone === 'warn' ? 'warn' : 'info'}`}>{note.text}</div> : null}

      <p className="muted small">
        استرجاع كلمة السر المتنسية بيشتغل بالإيميل بس دلوقتي. الاسترجاع بالموبايل مش متاح لحد ما يبقى فيه مسار رسائل
        SMS شغال، فمش بنعرضه على إنه شغال.
      </p>
    </Card>
  )
}
