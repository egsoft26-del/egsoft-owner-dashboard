import React, { useEffect, useState } from 'react'
import ReactDOM from 'react-dom/client'
import Dashboard from './App'
import LoginGate from './components/LoginGate'
import { PublicMenuScreen } from './screens/PublicMenu'
import { OrderPage } from './screens/OrderPage'
import { MenuOrderPage } from './screens/MenuOrderPage'
import { ComplaintPage } from './screens/ComplaintPage'
import { slugFromHash } from './lib/menu'
import { tableTokenFromHash } from './lib/order'
import { menuOrderSlugFromHash } from './lib/menuOrder'
import { complaintTokenFromHash } from './lib/complaints'
import './styles.css'

/**
 * الصفحات العامة بتتحدد من الرابط: المنيو، صفحة الطاولة، صفحة الشكوى، وصفحة
 * طلب المنيو (دليفري/تيك أواي). أي رابط تاني بيفتح لوحة المالك بعد الدخول.
 * الاسم بيتحسب من الـhash الحالي، والراوت بيتغيّر لما الـhash يتغيّر — عشان
 * زرار «اطلب» في المنيو يفتح صفحة الطلب من غير إعادة تحميل.
 */
type PublicRoute =
  | { kind: 'complaint' }
  | { kind: 'table'; slug: string }
  | { kind: 'menu-order'; slug: string }
  | { kind: 'menu'; slug: string }
  | { kind: 'dashboard' }

/** عناوين الصفحة اللي بتفتح لوحة المالك: الجذر. أي عنوان تاني مش معروف. */
const DASHBOARD_HASHES = new Set(['', '#', '#/', '#/home'])

/**
 * بيرجّع الصفحة اللي العنوان بيفتحها، أو null لو العنوان مش معروف.
 * null مش «لوحة المالك»: الزائر اللي واقف على صفحة عامة (منيو أو طاولة) لو
 * العنوان اتغيّر لحاجة مش معروفة، بيفضل مكانه. أي رجوع للوحة هنا معناه إن
 * العميل يطلب منه حساب مالك ما عندوش.
 */
function readRoute(): PublicRoute | null {
  if (complaintTokenFromHash()) return { kind: 'complaint' }
  const table = tableTokenFromHash()
  if (table) return { kind: 'table', slug: table }
  const order = menuOrderSlugFromHash()
  if (order) return { kind: 'menu-order', slug: order }
  const slug = slugFromHash()
  if (slug) return { kind: 'menu', slug }
  if (DASHBOARD_HASHES.has(window.location.hash)) return { kind: 'dashboard' }
  return null
}

const sameRoute = (a: PublicRoute, b: PublicRoute) => a.kind === b.kind && ('slug' in a ? a.slug : '') === ('slug' in b ? b.slug : '')

function Root() {
  const [route, setRoute] = useState<PublicRoute>(() => readRoute() ?? { kind: 'dashboard' })

  useEffect(() => {
    const onHash = () => {
      const next = readRoute()
      // عنوان مش معروف: منسيبش الزائر يقع في لوحة المالك، الصفحة اللي هو فيها زي ما هي
      if (!next) return
      // نفس الصفحة = مفيش إعادة رسم، عشان تنقّل اللوحة بين شاشاتها ما يلمسش حالتها
      setRoute((current) => (sameRoute(current, next) ? current : next))
    }
    window.addEventListener('hashchange', onHash)
    return () => window.removeEventListener('hashchange', onHash)
  }, [])

  if (route.kind === 'complaint') return <ComplaintPage />
  if (route.kind === 'table') return <OrderPage />
  if (route.kind === 'menu-order') return <MenuOrderPage />
  if (route.kind === 'menu') return <PublicMenuScreen />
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
