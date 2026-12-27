import { dayTotals, mergeExpenses, mergeReturns } from '../lib/aggregate'
import { CURRENCY_SYMBOL, durationLabel, formatAmount, formatMoney, timeLabel } from '../lib/format'
import { useEffect, useState, type FormEvent } from 'react'
import { Card, CardHead, Empty, MoreRow } from '../components/ui'
import { supabase } from '../lib/supabase'
import { readBranchSession } from '../lib/branchSession'
import { createBranch, listInstallRows, reissueInstallCode, type InstallRow } from '../lib/install'
import { AlertIcon, BagIcon, BoxIcon, WalletIcon } from '../components/icons'
import { MenuCard } from './MenuCard'
import { TablesCard } from './TablesCard'
import type { Branch } from '../data/types'
import type { Route } from '../components/ui'
import type { ScreenProps } from './shared'

interface MoreProps extends ScreenProps {
  onNavigate: (route: Route) => void
  alertCount: number
  sourceLabel: string
  sourceNote: string
  branches: Branch[]
  onSignOut?: () => void
  isDemo: boolean
  isAdmin?: boolean
  onBranchAdded: () => void
}

export function MoreScreen(props: MoreProps) {
  const totals = dayTotals(props.days)
  const returns = mergeReturns(props.days)
  const expenses = mergeExpenses(props.days).reduce((sum, line) => sum + line.amount, 0)
  const branchSession = readBranchSession()
  const lowStock = props.inventory.filter(
    (row) => row.currency === props.currency && row.quantity < row.reorderLevel
  ).length

  return (
    <div className="stack">
      {branchSession ? (
        <Card>
          <CardHead title="جلسة فرع" tag={branchSession.branchCode} />
          <p className="muted">
            انت داخل بكود الفرع {branchSession.branchCode} ({branchSession.branchName})، وبتشوف بيانات الفرع ده بس.
            الجلسة بتقفل لوحدها الساعة {new Date(branchSession.expiresAt).toLocaleTimeString('ar-EG-u-nu-latn', { hour: 'numeric', minute: '2-digit' })}
            ، وبعدها بتحتاج تدخل الكود وكلمة السر تاني.
          </p>
        </Card>
      ) : null}

      <Card>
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
        {props.branches.map((branch) => (
          <div className="branchrow" key={branch.id}>
            <div className="br-name">
              {branch.name}
              <span className="br-city">{branch.city}</span>
            </div>
            <div className="br-fig">
              <b>{CURRENCY_SYMBOL[branch.currency]}</b>
              <span>
                {(() => {
                  if (branch.handedOverAt) return 'اتسلّم لجهاز تاني'
                  const health = props.health.find((item) => item.branchId === branch.id)
                  if (!health || health.state === 'never') return 'لسه ما رفعش'
                  return health.state === 'live'
                    ? `آخر رفع ${health.lastSeenAt ? timeLabel(health.lastSeenAt) : '—'}`
                    : `متوقف من ${durationLabel(health.minutes ?? 0)}`
                })()}
              </span>
            </div>
          </div>
        ))}
        <p className="muted small">
          الفروع جاية من البيانات نفسها، فأي فرع جديد يضاف في المصدر يظهر هنا من غير أي تعديل في الموقع.
        </p>
      </Card>

      {!props.isDemo && !readBranchSession() && props.isAdmin ? (
        <Card>
          <MoreRow
            icon={<BagIcon size={16} />}
            label="أكواد الاشتراك"
            value="إصدار كود لفرع"
            onClick={() => props.onNavigate('admin')}
          />
        </Card>
      ) : null}

      {!props.isDemo && !readBranchSession() ? <MenuCard /> : null}

      {!props.isDemo && !readBranchSession() ? <TablesCard branches={props.branches} /> : null}

      {!props.isDemo && !readBranchSession() ? <InstallCodesCard onChanged={props.onBranchAdded} /> : null}

      {!props.isDemo && !readBranchSession() ? <AttachBranchCard onAdded={props.onBranchAdded} /> : null}

      {!props.isDemo && !readBranchSession() ? <AccountCard /> : null}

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


function AttachBranchCard({ onAdded }: { onAdded: () => void }) {
  const [code, setCode] = useState('')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [added, setAdded] = useState<string | null>(null)

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!supabase) return
    setBusy(true)
    setError('')
    const { data, error: rpcError } = await supabase.rpc('attach_branch', {
      p_code: code.trim(),
      p_password: password
    })
    if (rpcError) {
      setError(rpcError.message)
      setBusy(false)
      return
    }
    const result = data as { ok?: boolean; error?: string; branch?: { name?: string } } | null
    if (!result?.ok) {
      setError(result?.error ?? 'كود الفرع أو كلمة السر غلط.')
      setBusy(false)
      return
    }
    setAdded(result.branch?.name ?? code.trim().toUpperCase())
    setCode('')
    setPassword('')
    setBusy(false)
    onAdded()
  }

  return (
    <Card>
      <CardHead title="إضافة فرع لحسابك" tag="كود الفرع + كلمة السر" />
      {added ? (
        <>
          <div className="notice info">الفرع «{added}» بقى مربوط بحسابك وبيظهر في اللوحة.</div>
          <button type="button" className="linkbtn" onClick={() => setAdded(null)}>
            إضافة فرع تاني
          </button>
        </>
      ) : (
        <form onSubmit={submit}>
          <p className="muted small">
            الكود وكلمة السر اللي بيظهرهم تطبيق الفرع في إعداداته. الباسورد ده بتاع الفرع، مش بتاع حسابك.
          </p>
          <label className="field">
            كود الفرع
            <input value={code} onChange={(event) => setCode(event.target.value)} placeholder="KFS" required />
          </label>
          <label className="field">
            كلمة سر الفرع
            <input
              type="password"
              value={password}
              onChange={(event) => setPassword(event.target.value)}
              autoComplete="off"
              required
            />
          </label>
          {error ? <div className="notice warn">{error}</div> : null}
          <button className="primary-btn" type="submit" disabled={busy || !code || !password}>
            {busy ? 'بنراجع البيانات…' : 'ربط الفرع'}
          </button>
        </form>
      )}
    </Card>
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


/**
 * أكواد تنصيب الفروع: المالك بيعمل الفرع هنا وياخد كود لمرة واحدة يكتبه في تطبيق الفرع.
 * الكود بيظهر مرة واحدة بس وقت الإنشاء أو التجديد.
 */
function InstallCodesCard({ onChanged }: { onChanged: () => void }) {
  const [rows, setRows] = useState<InstallRow[]>([])
  const [name, setName] = useState('')
  const [currency, setCurrency] = useState('EGP')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [fresh, setFresh] = useState<{ branchName: string; installCode: string } | null>(null)
  const [copied, setCopied] = useState(false)

  const reload = async () => {
    const result = await listInstallRows()
    setRows(result.rows)
    if (result.error) setError(result.error)
  }

  useEffect(() => {
    void reload()
  }, [])

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError('')
    setFresh(null)
    const result = await createBranch(name, currency)
    setBusy(false)
    if (!result.ok) {
      setError(result.error ?? 'مقدرناش نعمل الفرع.')
      return
    }
    setFresh({ branchName: name.trim(), installCode: result.installCode ?? '' })
    setName('')
    await reload()
    onChanged()
  }

  const reissue = async (row: InstallRow) => {
    setBusy(true)
    setError('')
    const result = await reissueInstallCode(row.id)
    setBusy(false)
    if (!result.ok) {
      setError(result.error ?? 'مقدرناش نعمل كود جديد.')
      return
    }
    setFresh({ branchName: row.name, installCode: result.installCode ?? '' })
    await reload()
  }

  const copy = async () => {
    if (!fresh?.installCode) return
    try {
      await navigator.clipboard.writeText(fresh.installCode)
      setCopied(true)
      window.setTimeout(() => setCopied(false), 2500)
    } catch {
      setError('النسخ مش متاح في المتصفح ده. اكتب الكود بإيدك.')
    }
  }

  const required = rows.some((row) => row.require_install_code)

  return (
    <Card>
      <CardHead title="فروعي وأكواد التنصيب" tag={`${rows.length} فرع`} />
      <p className="muted small">
        كل فرع بيتعمل هنا وبياخد كود تنصيب لمرة واحدة تكتبه في تطبيق الفرع وقت التنصيب. الكود بيظهر مرة واحدة بس،
        ولو ضاع اعمل واحد جديد.
      </p>

      <form onSubmit={submit}>
        <label className="field">
          اسم الفرع الجديد
          <input value={name} onChange={(event) => setName(event.target.value)} placeholder="فرع المنصورة" />
        </label>
        <label className="field">
          عملة الفرع
          <select value={currency} onChange={(event) => setCurrency(event.target.value)}>
            <option value="EGP">جنيه مصري (ج.م)</option>
            <option value="SAR">ريال سعودي (ر.س)</option>
          </select>
        </label>
        <button className="primary-btn" type="submit" disabled={busy || !name.trim()}>
          {busy ? 'لحظة…' : 'إنشاء فرع وكود تنصيب'}
        </button>
      </form>

      {error ? <div className="notice warn">{error}</div> : null}

      {fresh ? (
        <div className="codebox">
          <span className="k">كود تنصيب «{fresh.branchName}» — يظهر مرة واحدة</span>
          <code>{fresh.installCode}</code>
          <div className="codefoot">
            <span>{required ? 'مطلوب في التطبيق وقت التنصيب' : 'التطبيق بيقبله لو المتجر بيطلب كود تنصيب'}</span>
            <button type="button" className="secondarybtn" onClick={() => void copy()}>
              {copied ? 'اتنسخ' : 'نسخ الكود'}
            </button>
          </div>
        </div>
      ) : null}

      {rows.length ? (
        <div className="codelist">
          {rows.map((row) => (
            <div className="coderow" key={row.id}>
              <div className="cl-top">
                <b>{row.name}</b>
                <span className={`pill ${row.install_pending ? 'on' : row.install_code_used_at ? 'on' : 'off'}`}>
                  {row.install_pending ? 'كود جاهز' : row.install_code_used_at ? 'اتنصّب' : 'مفيش كود'}
                </span>
              </div>
              <div className="cl-mid">
                <span>{row.code}</span>
                <span>{row.currency === 'SAR' ? 'ر.س' : 'ج.م'}</span>
                {row.last_seen_at ? <span>آخر رفع {new Date(row.last_seen_at).toLocaleDateString('ar-EG-u-nu-latn')}</span> : null}
              </div>
              <div className="cl-foot">
                <span>
                  {row.install_code_used_at
                    ? `اتنصّب ${new Date(row.install_code_used_at).toLocaleDateString('ar-EG-u-nu-latn')}`
                    : row.install_pending
                      ? 'كود لسه ما اتستخدمش'
                      : 'مفيش كود شغال'}
                </span>
                <button type="button" className="secondarybtn" onClick={() => void reissue(row)} disabled={busy}>
                  كود تنصيب جديد
                </button>
              </div>
            </div>
          ))}
        </div>
      ) : (
        <Empty text="لسه مفيش فروع. اعمل فرع من فوق." />
      )}
    </Card>
  )
}
