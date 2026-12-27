import React from 'react'
import ReactDOM from 'react-dom/client'
import Dashboard from './App'
import LoginGate from './components/LoginGate'
import './styles.css'

ReactDOM.createRoot(document.getElementById('root')!).render(
  <React.StrictMode>
    <LoginGate>
      <Dashboard />
    </LoginGate>
  </React.StrictMode>
)
