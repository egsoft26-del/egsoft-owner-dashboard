import React, { useEffect, useState } from 'react'
import ReactDOM from 'react-dom/client'
import Dashboard from './App'
import LoginGate from './components/LoginGate'
import { PublicMenuScreen } from './screens/PublicMenu'
import { OrderPage } from './screens/OrderPage'
import { MenuOrderPage } from './screens/MenuOrderPage'
import { ComplaintPage } from './screens/ComplaintPage'
import { CustomerHome } from './screens/CustomerHome'
import { resolveRoute, type LocalStore, type PublicRoute } from './lib/route'
import './styles.css'

/**
 * الصفحات العامة بتتحدد من الرابط: المنيو، صفحة الطاولة، صفحة الشكوى، وصفحة
 * طلب المنيو (دليفري/تيك أواي). لوحة المالك ليها عنوان واحد بس (#/owner)
 * ومش مربوط من أي صفحة عامة.
 *
 * الجذر: لو الجهاز عليه طاولة أو طلب محفوظ، بيفتح صفحة الطاولة على طول؛
 * غير كده بيفتح صفحة العميل. مفيش حالة واحدة الجذر بيفتح فيها اللوجين.
 */
const browserStore = (): LocalStore | null => {
  try {
    return window.localStorage
  } catch {
    return null
  }
}

const sameRoute = (a: PublicRoute, b: PublicRoute) =>
  a.kind === b.kind && ('slug' in a ? a.slug : '') === ('slug' in b ? b.slug : '')

/** بيستبدل العنوان بالرابط اللي الراوت اتحسب منه، من غير خطوة زيادة في الرجوع. */
function applyRedirect(redirect: string | undefined) {
  if (!redirect || window.location.hash === redirect) return
  window.history.replaceState(null, '', redirect)
}

function Root() {
  const [route, setRoute] = useState<PublicRoute>(() => {
    const resolved = resolveRoute(window.location.hash, browserStore())
    applyRedirect(resolved.redirect)
    return resolved.route
  })

  useEffect(() => {
    const onHash = () => {
      const resolved = resolveRoute(window.location.hash, browserStore())
      applyRedirect(resolved.redirect)
      // نفس الصفحة = مفيش إعادة رسم، عشان تنقّل اللوحة بين شاشاتها ما يلمسش حالتها
      setRoute((current) => (sameRoute(current, resolved.route) ? current : resolved.route))
    }
    window.addEventListener('hashchange', onHash)
    return () => window.removeEventListener('hashchange', onHash)
  }, [])

  // عنوان التاب: اللوحة اسمها لوحدها، وصفحات العميل باسم المحل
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
