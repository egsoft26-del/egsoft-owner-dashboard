import React from 'react'
import ReactDOM from 'react-dom/client'
import Dashboard from './App'
import LoginGate from './components/LoginGate'
import { PublicMenuScreen } from './screens/PublicMenu'
import { OrderPage } from './screens/OrderPage'
import { slugFromHash } from './lib/menu'
import { tableTokenFromHash } from './lib/order'
import './styles.css'

// صفحة المنيو عامة: أي رابط #/menu/<slug> بيعرض المنيو من غير أي تسجيل دخول
const isPublicMenu = Boolean(slugFromHash())
const isTableOrder = Boolean(tableTokenFromHash())

ReactDOM.createRoot(document.getElementById('root')!).render(
  <React.StrictMode>
    {isTableOrder ? (
      <OrderPage />
    ) : isPublicMenu ? (
      <PublicMenuScreen />
    ) : (
      <LoginGate>
        <Dashboard />
      </LoginGate>
    )}
  </React.StrictMode>
)
