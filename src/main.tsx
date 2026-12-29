import React, { useEffect, useState } from 'react'
import ReactDOM from 'react-dom/client'
import Dashboard from './App'
import LoginGate from './components/LoginGate'
import { PublicMenuScreen } from './screens/PublicMenu'
import { OrderPage } from './screens/OrderPage'
import { MenuOrderPage } from './screens/MenuOrderPage'
import { ComplaintPage } from './screens/ComplaintPage'
import { CustomerHome } from './screens/CustomerHome'
import { OWNER_HASH, resolveRoute, type PublicRoute } from './lib/route'
import './styles.css'

/**
 * الصفحات العامة بتتحدد من الرابط: المنيو، صفحة الطاولة، صفحة الشكوى، وصفحة
 * طلب المنيو (دليفري/تيك أواي). لوحة المالك ليها عنوان واحد بس (#/owner)
 * ومش مربوط من أي صفحة عامة.
 *
 * الجذر: صفحة اختيار للعميل — «أنا في المطعم» أو «دليفري أو تيك أواي».
 * مفيش تحويل تلقائي لطاولة ولا لوجين.
 */
/**
 * العناوين النضيفة اللي بقت مستخدمة ومطبوعة على الترابيزات:
 * /owner، /menu/<الاسم>، /order/<الاسم>، /table/<الكود>، /t/<الكود>، /c/<الكود>.
 * المسار بيتحوّل لعنوان الـhash قبل أول رسم، فكل رابط قديم أو مطبوع بيفتح نفس الصفحة
 * بدل ما يقع على 404.
 */
export function hashFromPath(pathname: string): string {
  const path = pathname.replace(/\/+$/, '')
  if (path === '/owner') return OWNER_HASH
  let match = path.match(/^\/menu\/([A-Za-z0-9-]+)$/)
  if (match) return `#/menu/${match[1].toLowerCase()}`
  match = path.match(/^\/order\/([A-Za-z0-9-]+)$/)
  if (match) return `#/menu/${match[1].toLowerCase()}/order`
  match = path.match(/^\/(?:table|t)\/([A-Za-z0-9]+)$/)
  if (match) return `#/t/${match[1].toLowerCase()}`
  match = path.match(/^\/c\/([A-Za-z0-9]+)$/)
  if (match) return `#/c/${match[1].toLowerCase()}`
  return ''
}

if (!window.location.hash) {
  const bridged = hashFromPath(window.location.pathname)
  if (bridged) window.history.replaceState(null, '', `/${bridged}`)
}

const sameRoute = (a: PublicRoute, b: PublicRoute) =>
  a.kind === b.kind && ('slug' in a ? a.slug : '') === ('slug' in b ? b.slug : '')

function Root() {
  const [route, setRoute] = useState<PublicRoute>(() => resolveRoute(window.location.hash))

  useEffect(() => {
    const onHash = () => {
      const next = resolveRoute(window.location.hash)
      // نفس الصفحة = مفيش إعادة رسم، عشان تنقّل اللوحة بين شاشاتها ما يلمسش حالتها
      setRoute((current) => (sameRoute(current, next) ? current : next))
    }
    window.addEventListener('hashchange', onHash)
    return () => window.removeEventListener('hashchange', onHash)
  }, [])

  // عنوان التاب: اللوحة اسمها لوحدها، وصفحات العميل باسم الموقع
  useEffect(() => {
    document.title = route.kind === 'owner' ? 'EGSOFT | لوحة المالك' : 'EGSOFT'
  }, [route.kind])

  if (route.kind === 'complaint') return <ComplaintPage />
  if (route.kind === 'table') return <OrderPage />
  if (route.kind === 'menu-order') return <MenuOrderPage />
  if (route.kind === 'menu') return <PublicMenuScreen />
  if (route.kind === 'home') return <CustomerHome />
  return (
    <LoginGate>
      <Dashboard />
    </LoginGate>
  )
}

ReactDOM.createRoot(document.getElementById('root')!).render(
  <React.StrictMode>
    <Root />
  </React.StrictMode>
)
