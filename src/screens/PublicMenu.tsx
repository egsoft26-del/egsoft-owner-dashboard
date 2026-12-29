import { useEffect, useRef, useState } from 'react'
import { loadMenu, menuRevision, money, priceLabel, type PublicMenu } from '../lib/menu'
import { CategoryChips, useCategoryFilter } from '../components/CategoryTabs'
import { LAST_MENU_KEY, menuPath, menuSlugFromAddress, orderPath } from '../lib/route'

/**
 * منيو الزائر: صفحة عامة، من غير تسجيل دخول، وبتقرا من دالة واحدة بالمفتاح اللطيف.
 * بتسحب المنيو مرة واحدة، وبعدها بتسأل على رقم النسخة بس كل دقيقة وهي ظاهرة.
 */
export function PublicMenuScreen() {
  const [slug, setSlug] = useState(menuSlugFromAddress())
  const [menu, setMenu] = useState<PublicMenu | null>(null)
  const [error, setError] = useState('')
  const [loading, setLoading] = useState(true)
  const revisionRef = useRef<number | null>(null)
  const categories = menu?.categories ?? []
  const { index: activeCategory, pick: pickCategory, listRef } = useCategoryFilter(categories.length)

  useEffect(() => {
    const onAddress = () => setSlug(menuSlugFromAddress())
    window.addEventListener('hashchange', onAddress)
    window.addEventListener('popstate', onAddress)
    return () => {
      window.removeEventListener('hashchange', onAddress)
      window.removeEventListener('popstate', onAddress)
    }
  }, [])

  useEffect(() => {
    if (!slug) {
      setError('الرابط مش مظبوط.')
      setLoading(false)
      return
    }
    let cancelled = false
    setLoading(true)
    void loadMenu(slug).then((result) => {
      if (cancelled) return
      setLoading(false)
      if (!result.ok) {
        setError('المنيو ده مش متاح دلوقتي.')
        setMenu(null)
        return
      }
      revisionRef.current = result.revision ?? null
      setMenu(result)
      try {
        window.localStorage.setItem(LAST_MENU_KEY, result.slug ?? slug)
      } catch {
        // التخزين مقفول: الصفحة شغالة عادي
      }
      // العنوان اللي في الرابط قديم: بنوديه لعنوان الفرع الحالي في شريط العنوان
      if (result.slug && result.slug !== slug) {
        window.history.replaceState(null, '', menuPath(result.slug))
        setSlug(result.slug)
      }
    })
    return () => {
      cancelled = true
    }
  }, [slug])

  // نسأل على رقم النسخة بس، ولما يتغيّر بنسحب المنيو كامل
  useEffect(() => {
    if (!slug) return
    let stopped = false

    const check = async () => {
      if (stopped || document.visibilityState !== 'visible') return
      const revision = await menuRevision(slug)
      if (stopped || revision === null) return
      if (revisionRef.current !== null && revision !== revisionRef.current) {
        const fresh = await loadMenu(slug)
        if (!stopped && fresh.ok) {
          revisionRef.current = fresh.revision ?? revision
          setMenu(fresh)
        }
      } else if (revisionRef.current === null) {
        revisionRef.current = revision
      }
    }

    const timer = window.setInterval(() => void check(), 60_000)
    const onVisible = () => {
      if (document.visibilityState === 'visible') void check()
    }
    document.addEventListener('visibilitychange', onVisible)
    return () => {
      stopped = true
      window.clearInterval(timer)
      document.removeEventListener('visibilitychange', onVisible)
    }
  }, [slug])

  useEffect(() => {
    if (menu?.shop_name) document.title = `${menu.shop_name} — المنيو`
  }, [menu])

  if (loading) {
    return (
      <div className="menu-page">
        <div className="menu-shell">
          <p className="menu-loading">بنحمّل المنيو…</p>
        </div>
      </div>
    )
  }

  if (error || !menu) {
    return (
      <div className="menu-page">
        <div className="menu-shell">
          <h1 className="menu-title">المنيو</h1>
          <p className="menu-note">{error || 'المنيو ده مش متاح دلوقتي.'}</p>
        </div>
      </div>
    )
  }

  const currency = menu.currency ?? 'EGP'
  const category = categories[activeCategory]

  return (
    <div className={slug ? 'menu-page has-order-bar' : 'menu-page'}>
      <header className="menu-head">
        <h1 className="menu-title">{menu.shop_name}</h1>
        <p className="menu-branch">{menu.branch_name}</p>
        {menu.note ? <p className="menu-note">{menu.note}</p> : null}
      </header>

      <CategoryChips
        names={categories.map((entry) => entry.name)}
        active={activeCategory}
        onPick={pickCategory}
      />

      <main className="menu-shell" ref={listRef}>
        {category ? (
          <section className="menu-cat">
            <h2>{category.name}</h2>
            {category.description ? <p className="menu-cat-note">{category.description}</p> : null}
            <ul>
              {category.items.map((item) => (
                <li key={item.name} className={item.available ? '' : 'off'}>
                  <div className="mi-top">
                    <span className="mi-name">{item.name}</span>
                    <span className="mi-price">{priceLabel(item, currency)}</span>
                  </div>
                  {item.description ? <p className="mi-desc">{item.description}</p> : null}
                  {item.variants.length ? (
                    <ul className="mi-variants">
                      {item.variants.map((variant) => (
                        <li key={variant.name} className={variant.available ? '' : 'off'}>
                          <span>{variant.name}</span>
                          <span>{money(variant.price, currency)}</span>
                        </li>
                      ))}
                    </ul>
                  ) : null}
                  {!item.available ? <span className="mi-off">غير متوفر</span> : null}
                </li>
              ))}
            </ul>
          </section>
        ) : (
          <p className="menu-note">المنيو لسه ما اترفعش.</p>
        )}
      </main>

      {/* نفس الرابط اللي على كود QR: العميل بيفتح المنيو ويقدر يطلب دليفري أو تيك أواي من هنا */}
      {slug ? (
        <div className="ord-bar">
          <a className="ord-bar-btn ord-bar-link" href={orderPath(slug)}>
            <span>اطلب دليفري أو تيك أواي</span>
            <b>اطلب</b>
          </a>
        </div>
      ) : null}

      <footer className="menu-foot">
        <span>{menu.shop_name}</span>
        {menu.updated_at ? (
          <span>
            آخر تحديث{' '}
            {new Date(menu.updated_at).toLocaleString('ar-EG-u-nu-latn', {
              day: 'numeric',
              month: 'long',
              hour: 'numeric',
              minute: '2-digit'
            })}
          </span>
        ) : null}
      </footer>
    </div>
  )
}
