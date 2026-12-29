import { useEffect, useState } from 'react'
import { createPortal } from 'react-dom'
import { QRCodeSVG } from 'qrcode.react'
import { Card, CardHead, Empty } from '../components/ui'
import { PrintSheet } from '../components/PrintSheet'
import {
  checkMenuSlug,
  listBranchMenus,
  listPublicLinks,
  menuDeliveryUrl,
  regenerateMenuSlug,
  saveMenuSlug,
  type BranchMenuRow,
  type PublicLinkTable
} from '../lib/menu'

/** صف الفرع في الكارت: بيانات المنيو + الرابطين + أكواد الطاولات */
type Row = {
  id: string
  name: string
  menu_slug: string | null
  menu_url: string | null
  revision: number
  is_published: boolean
  updated_at: string | null
  items_count: number
  /** بيانات المنيو (عدد الأصناف وآخر تحديث) وصلت ولا لأ */
  has_meta: boolean
  delivery_url: string
  tables: PublicLinkTable[]
}

const when = (iso: string | null) =>
  iso
    ? new Date(iso).toLocaleString('ar-EG-u-nu-latn', {
        day: 'numeric',
        month: 'long',
        hour: 'numeric',
        minute: '2-digit'
      })
    : '—'

/**
 * روابط الفرع على النت، كل واحد لوحده وبكوده:
 *   • رابط المنيو: الصفحة اللي بتعرض الأصناف.
 *   • رابط الدليفري/التيك أواي: رابط دايم بيتنشر على السوشيال.
 *   • أكواد الطاولات: كل طاولة بكودها اللي بيتطبع ويلزق على الطربيزة.
 */
export function MenuCard() {
  const [rows, setRows] = useState<Row[]>([])
  const [loaded, setLoaded] = useState(false)
  const [error, setError] = useState('')
  const [copied, setCopied] = useState<string | null>(null)
  const [confirming, setConfirming] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const [printing, setPrinting] = useState<{ title: string; value: string; line: string } | null>(null)
  // تعديل عنوان المنيو: المالك بيكتبه بنفسه، وبنقول له فاضي ولا محجوز قبل الحفظ
  const [editing, setEditing] = useState<string | null>(null)
  const [draft, setDraft] = useState('')
  const [slugNote, setSlugNote] = useState<{ tone: 'ok' | 'warn'; text: string } | null>(null)

  const reload = async () => {
    // الفروع بتيجي من الروابط العامة (بتشتغل بجلسة الموقع)، وبيانات المنيو
    // (عدد الأصناف وآخر تحديث) بتتضاف عليها لو متاحة.
    const [menus, links] = await Promise.all([listBranchMenus(), listPublicLinks()])
    const meta = new Map<string, BranchMenuRow>((menus.rows ?? []).map((row) => [row.id, row]))
    const source: Row[] = links.rows.length
      ? links.rows.map((row) => {
          const extra = meta.get(row.id)
          return {
            id: row.id,
            name: row.name,
            menu_slug: row.menu_slug,
            menu_url: row.menu_url ?? extra?.menu_url ?? null,
            revision: extra?.revision ?? 0,
            is_published: row.is_published ?? extra?.is_published ?? false,
            updated_at: extra?.updated_at ?? null,
            items_count: extra?.items_count ?? 0,
            has_meta: Boolean(extra),
            delivery_url: row.delivery_url ?? menuDeliveryUrl(row.menu_url),
            tables: row.tables ?? []
          }
        })
      : menus.rows.map((row) => ({
          ...row,
          menu_url: row.menu_url ?? null,
          has_meta: true,
          delivery_url: menuDeliveryUrl(row.menu_url),
          tables: []
        }))
    setRows(source)
    setError(links.rows.length ? '' : menus.error ?? links.error ?? '')
    setLoaded(true)
  }

  useEffect(() => {
    void reload()
  }, [])

  // الطباعة: بنستنى الورقة تترسم، بعدها بنفتح حوار الطباعة
  useEffect(() => {
    if (!printing) return
    const timer = window.setTimeout(() => {
      window.print()
      setPrinting(null)
    }, 250)
    return () => window.clearTimeout(timer)
  }, [printing])

  const copy = async (value: string, key: string) => {
    try {
      await navigator.clipboard.writeText(value)
      setCopied(key)
      window.setTimeout(() => setCopied((current) => (current === key ? null : current)), 2500)
    } catch {
      setError('النسخ مش متاح في المتصفح ده. اختار الرابط وانسخه بإيدك.')
    }
  }

  const openSlugEditor = (row: Row) => {
    setEditing(row.id)
    setDraft(row.menu_slug ?? '')
    setSlugNote(null)
    setError('')
  }

  const saveSlug = async (row: Row) => {
    const clean = draft.trim().toLowerCase()
    if (!clean) return
    setBusy(true)
    setSlugNote(null)
    setError('')
    const check = await checkMenuSlug(clean)
    if (!check.ok) {
      setBusy(false)
      setSlugNote({ tone: 'warn', text: check.error ?? 'العنوان ده مش متاح.' })
      return
    }
    const result = await saveMenuSlug(row.id, clean)
    setBusy(false)
    if (!result.ok) {
      setSlugNote({ tone: 'warn', text: result.error ?? 'مقدرناش نحفظ العنوان.' })
      return
    }
    setEditing(null)
    setSlugNote({
      tone: 'ok',
      text: `العنوان بقى ${result.menu_slug}. الرابط القديم لسه شغال وبيوصل لنفس المنيو.`
    })
    await reload()
  }

  const regenerate = async (row: Row) => {
    setBusy(true)
    setError('')
    const result = await regenerateMenuSlug(row.id)
    setBusy(false)
    setConfirming(null)
    if (!result.ok) {
      setError(result.error ?? 'مقدرناش نغيّر الرابط.')
      return
    }
    await reload()
  }

  return (
    <Card>
      <CardHead title="منيو الفرع على النت" tag={`${rows.length} فرع`} />
      <p className="muted small">
        المنيو اللي بتحفظه في تطبيق الفرع بيظهر لوحده على صفحة عامة، والزائر بيفتحها من كود QR. الصفحة دي بتعرض
        الأصناف والأسعار بس، مفيش أي حاجة عن التكلفة أو المخزون.
      </p>

      {error ? <div className="notice warn">{error}</div> : null}
      {slugNote ? <div className={`notice ${slugNote.tone === 'ok' ? 'ok' : 'warn'}`}>{slugNote.text}</div> : null}

      {!loaded ? (
        <p className="muted">جارٍ التحميل…</p>
      ) : rows.length ? (
        <div className="codelist">
          {rows.map((row) => (
            <div className="coderow" key={row.id}>
              <div className="cl-top">
                <b>{row.name}</b>
                <span className={`pill ${row.is_published ? 'on' : 'off'}`}>
                  {row.is_published ? 'المنيو منشور' : 'لسه ما اترفعش'}
                </span>
              </div>

              {row.is_published ? (
                <>
                  {row.has_meta ? (
                    <div className="cl-mid">
                      <span>{row.items_count} صنف</span>
                      <span>آخر تحديث {when(row.updated_at)}</span>
                    </div>
                  ) : null}

                  {row.menu_url ? (
                    <div className="qrrow">
                      <div className="qrimg">
                        <QRCodeSVG value={row.menu_url} size={96} level="M" marginSize={2} />
                      </div>
                      <div className="qrside">
                        <span className="qrlabel">رابط المنيو</span>
                        <div className="menulink" dir="ltr">
                          {row.menu_url}
                        </div>
                        <div className="rowline">
                          <button
                            type="button"
                            className="secondarybtn"
                            onClick={() => void copy(row.menu_url ?? '', row.id)}
                          >
                            {copied === row.id ? 'اتنسخ' : 'نسخ الرابط'}
                          </button>
                          <a className="secondarybtn" href={row.menu_url} target="_blank" rel="noreferrer">
                            فتح المنيو
                          </a>
                        </div>
                      </div>
                    </div>
                  ) : null}

                  {/* رابط الدليفري: دايم، بيتنشر على السوشيال، مالوش علاقة بأي طاولة */}
                  <div className="qrrow linkrow">
                    <div className="qrimg">
                      <QRCodeSVG value={row.delivery_url} size={96} level="M" marginSize={2} />
                    </div>
                    <div className="qrside">
                      <span className="qrlabel">رابط الدليفري والتيك أواي</span>
                      <div className="menulink" dir="ltr">
                        {row.delivery_url}
                      </div>
                      <p className="muted small qrnote">
                        الرابط ده دايم: انشره على انستجرام وفيسبوك وتيك توك، أو حطه على أيقونة على الموبايل. بيفتح
                        الطلب على طول، ومفيهوش أي حاجة عن الطاولات.
                      </p>
                      <div className="rowline">
                        <button
                          type="button"
                          className="secondarybtn"
                          onClick={() => void copy(row.delivery_url, row.id + ':delivery')}
                        >
                          {copied === row.id + ':delivery' ? 'اتنسخ' : 'نسخ الرابط'}
                        </button>
                        <a className="secondarybtn" href={row.delivery_url} target="_blank" rel="noreferrer">
                          فتح صفحة الطلب
                        </a>
                      </div>
                    </div>
                  </div>

                  {/* أكواد الطاولات: كل طاولة بكودها، للطباعة واللزق على الترابيزة */}
                  <div className="tableqrs">
                    <span className="qrlabel">أكواد الطاولات</span>
                    {row.tables.length ? (
                      <div className="tableqrgrid">
                        {row.tables.map((table) => (
                          <div className="tableqr" key={table.id}>
                            <div className="qrimg">
                              <QRCodeSVG value={table.table_url} size={72} level="M" marginSize={2} />
                            </div>
                            <b>طاولة {table.label}</b>
                            <div className="rowline">
                              <button
                                type="button"
                                className="linkbtn"
                                onClick={() => void copy(table.table_url, table.id)}
                              >
                                {copied === table.id ? 'اتنسخ' : 'نسخ'}
                              </button>
                              <button
                                type="button"
                                className="linkbtn"
                                onClick={() =>
                                  setPrinting({
                                    title: `${row.name} · طاولة ${table.label}`,
                                    value: table.table_url,
                                    line: 'امسح الكود واطلب من الطاولة'
                                  })
                                }
                              >
                                طباعة
                              </button>
                            </div>
                          </div>
                        ))}
                      </div>
                    ) : (
                      <p className="muted small">لسه مفيش طاولات على الفرع ده. أرقام الطاولات بتيجي من تطبيق الفرع.</p>
                    )}
                  </div>

                  <div className="cl-foot">
                    <button
                      type="button"
                      className="secondarybtn"
                      onClick={() => (editing === row.id ? setEditing(null) : openSlugEditor(row))}
                    >
                      تعديل العنوان
                    </button>
                    <button
                      type="button"
                      className="secondarybtn"
                      onClick={() => setConfirming(confirming === row.id ? null : row.id)}
                    >
                      تغيير الرابط
                    </button>
                  </div>

                  {editing === row.id ? (
                    <div className="notice info slugedit">
                      <label className="field">
                        عنوان المنيو
                        <input
                          value={draft}
                          dir="ltr"
                          placeholder="nesta-menu"
                          maxLength={40}
                          onChange={(event) => {
                            setDraft(event.target.value.toLowerCase().replace(/[^a-z0-9-]/g, '-'))
                            setSlugNote(null)
                          }}
                        />
                      </label>
                      <p className="muted small">
                        حروف إنجليزية صغيرة وأرقام وشرطة بس. الرابط بيبقى
                        <span dir="ltr"> …/#/menu/{draft || '…'} </span>
                        والرابط القديم بيفضل شغال.
                      </p>
                      <div className="rowline" style={{ marginTop: 8 }}>
                        <button type="button" className="primary-btn" disabled={busy || !draft.trim()} onClick={() => void saveSlug(row)}>
                          {busy ? 'لحظة…' : 'اتأكد من العنوان واحفظه'}
                        </button>
                        <button type="button" className="linkbtn" onClick={() => setEditing(null)}>
                          إلغاء
                        </button>
                      </div>
                    </div>
                  ) : null}

                  {confirming === row.id ? (
                    <div className="notice warn">
                      لو غيّرت الرابط، كل كود مطبوع أو معلّق على الطربيزة هيبطّل يفتح المنيو، وهتحتاج تطبع واحد جديد.
                      <div className="rowline" style={{ marginTop: 8 }}>
                        <button
                          type="button"
                          className="secondarybtn"
                          disabled={busy}
                          onClick={() => void regenerate(row)}
                        >
                          {busy ? 'لحظة…' : 'أيوه، غيّر الرابط'}
                        </button>
                        <button type="button" className="linkbtn" onClick={() => setConfirming(null)}>
                          إلغاء
                        </button>
                      </div>
                    </div>
                  ) : null}
                </>
              ) : (
                <p className="muted small">
                  افتح تطبيق الفرع، احفظ المنيو مرة واحدة، وبعدها الرابط والكود بيشتغلوا هنا.
                </p>
              )}
            </div>
          ))}
        </div>
      ) : (
        <Empty text="لسه مفيش فروع على حسابك." />
      )}

      {printing
        ? createPortal(
            <PrintSheet title={printing.title} value={printing.value} line={printing.line} />,
            document.body
          )
        : null}
    </Card>
  )
}
