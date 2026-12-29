import { useEffect, useState } from 'react'
import { loadPublicHome, type PublicHome } from '../lib/menu'
import { LAST_MENU_KEY, deliveryHash, lastMenuSlug } from '../lib/route'

/**
 * صفحة الجذر: العميل بيختار بنفسه.
 *   • «أنا في المطعم» — يمسح الكود اللي على الترابيزة.
 *   • «دليفري أو تيك أواي» — رابط دليفري دايم، من غير أي كلام عن طاولات.
 *
 * مفيش تحويل تلقائي لطاولة: الجهاز اللي طلب من طاولة قبل كده بيفتح نفس الصفحة دي،
 * عشان اللي بره المحل ما يتودّاش لصفحة طاولة بالغلط.
 */
export function CustomerHome() {
  const [home, setHome] = useState<PublicHome | null>(null)
  const [remembered] = useState(() => {
    try {
      return lastMenuSlug(window.localStorage)
    } catch {
      return ''
    }
  })

  useEffect(() => {
    let cancelled = false
    void loadPublicHome().then((result) => {
      if (cancelled) return
      setHome(result)
      // رابط المحل اللي الموقع بيرد بيه: بنحفظه عشان المرة الجاية تفتح على طول
      if (result.ok && result.menu_slug) {
        try {
          window.localStorage.setItem(LAST_MENU_KEY, result.menu_slug)
        } catch {
          // التخزين مقفول: الصفحة شغالة عادي
        }
      }
    })
    return () => {
      cancelled = true
    }
  }, [])

  const slug = home?.menu_slug ?? remembered
  const deliveryHref = deliveryHash(slug)
  const shop = home?.shop_name?.trim() || ''

  return (
    <div className="menu-page">
      <header className="menu-head">
        <h1 className="menu-title">{shop || 'اطلب من المطعم'}</h1>
        <p className="menu-branch">إنت فين دلوقتي؟</p>
      </header>

      <main className="menu-shell">
        <section className="home-card home-pick">
          <span className="home-mark" aria-hidden="true">
            ▣
          </span>
          <h2>أنا في المطعم</h2>
          <p className="menu-note">
            امسح الكود اللي على الترابيزة، وهيفتح لك منيو المحل وتقدر تطلب من عليه على طول.
          </p>
          <p className="menu-note home-quiet">لو الكود مش معاك، اطلب من اللي في المحل رابط الترابيزة.</p>
        </section>

        {deliveryHref ? (
          <a className="home-card home-pick home-delivery" href={deliveryHref}>
            <span className="home-mark" aria-hidden="true">
              ⌂
            </span>
            <h2>دليفري أو تيك أواي</h2>
            <p className="menu-note">اطلب من المنيو وتوصلك، أو تعالى خده بنفسك.</p>
            <span className="home-go">اطلب دلوقتي</span>
          </a>
        ) : null}
      </main>
    </div>
  )
}
