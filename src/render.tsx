import React, { useEffect, useState } from 'react'
import ReactDOM from 'react-dom/client'
import Dashboard from './App'
import LoginGate from './components/LoginGate'
import { PublicMenuScreen } from './screens/PublicMenu'
import { OrderPage } from './screens/OrderPage'
import { MenuOrderPage } from './screens/MenuOrderPage'
import { ComplaintPage } from './screens/ComplaintPage'
import { CustomerHome } from './screens/CustomerHome'
import { canonicalPath, routeFromPath, upgradeHashAddress, resolveRoute, type PublicRoute } from './lib/route'

/**
 * الصفحات العامة بتتحدد من الرابط: المنيو، صفحة الطاولة، صفحة الشكوى، وصفحة
 * طلب المنيو (دليفري/تيك أواي). لوحة المالك ليها عنوان واحد بس (#/owner)
 * ومش مربوط من أي صفحة عامة.
 *
 * الجذر: صفحة اختيار للعميل — «أنا في المطعم» أو «دليفري أو تيك أواي».
 * مفيش تحويل تلقائي لطاولة ولا لوجين.
 */
const sameRoute = (a: PublicRoute, b: PublicRoute) =>
  a.kind === b.kind && ('slug' in a ? a.slug : '') === ('slug' in b ? b.slug : '')

// المسار الحقيقي هو الأساس. العنوان القديم بالـ# بيتحوّل للمسار الجديد أول ما الصفحة تفتح،
// فالأكواد اللي اتطبع قبل التغيير ده بتفضل شغالة.
const readRoute = (): PublicRoute => {
  const path = routeFromPath(window.location.pathname)
  if (path) return path
  const upgrade = upgradeHashAddress(window.location.pathname, window.location.hash)
  if (upgrade) {
    window.history.replaceState(null, '', upgrade)
    return routeFromPath(upgrade) || resolveRoute(window.location.hash)
  }
  return resolveRoute(window.location.hash)
}

function Root() {
  const [route, setRoute] = useState<PublicRoute>(() => readRoute())

  useEffect(() => {
    const onAddressChange = () => {
      const next = readRoute()
      // نفس الصفحة = مفيش إعادة رسم، عشان تنقّل اللوحة بين شاشاتها ما يلمسش حالتها
      setRoute((current) => (sameRoute(current, next) ? current : next))
    }
    window.addEventListener('popstate', onAddressChange)
    window.addEventListener('hashchange', onAddressChange)
    return () => {
      window.removeEventListener('popstate', onAddressChange)
      window.removeEventListener('hashchange', onAddressChange)
    }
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
