import { useEffect, useRef, useState } from 'react'
import { turnstileEnabled, turnstileSiteKey } from '../lib/turnstile'

/**
 * ويدجت Turnstile: بيتحمّل مرة واحدة، ويرجّع التوكن لأبوه.
 * التوكن بيتحرق بعد أول استخدام، فالأب بيغيّر resetKey بعد كل محاولة فاشلة
 * عشان الويدجت يطلب تأكيد جديد.
 */

type TurnstileApi = {
  render: (element: HTMLElement, options: Record<string, unknown>) => string
  reset: (id?: string) => void
  remove: (id?: string) => void
}

declare global {
  interface Window {
    turnstile?: TurnstileApi
  }
}

const SCRIPT = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit'
let loading: Promise<void> | null = null

function loadScript(): Promise<void> {
  if (window.turnstile) return Promise.resolve()
  if (loading) return loading
  loading = new Promise<void>((resolve, reject) => {
    const script = document.createElement('script')
    script.src = SCRIPT
    script.async = true
    script.defer = true
    script.onload = () => resolve()
    script.onerror = () => reject(new Error('turnstile'))
    document.head.appendChild(script)
  })
  return loading
}

export function TurnstileWidget({
  onToken,
  resetKey = 0
}: {
  onToken: (token: string | null) => void
  resetKey?: number
}) {
  const holder = useRef<HTMLDivElement | null>(null)
  const widget = useRef<string | null>(null)
  const [failed, setFailed] = useState(false)
  const enabled = turnstileEnabled()

  useEffect(() => {
    if (!enabled) return
    let cancelled = false
    void loadScript()
      .then(() => {
        if (cancelled || !holder.current || !window.turnstile) return
        widget.current = window.turnstile.render(holder.current, {
          sitekey: turnstileSiteKey(),
          language: 'ar',
          theme: 'light',
          callback: (token: string) => {
            setFailed(false)
            onToken(token)
          },
          'expired-callback': () => onToken(null),
          'timeout-callback': () => onToken(null),
          'error-callback': () => {
            setFailed(true)
            onToken(null)
          }
        })
      })
      .catch(() => setFailed(true))
    return () => {
      cancelled = true
      if (widget.current && window.turnstile) {
        try {
          window.turnstile.remove(widget.current)
        } catch {
          // الويدجت اتشال خلاص
        }
        widget.current = null
      }
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [enabled])

  useEffect(() => {
    if (!enabled || !widget.current || !window.turnstile) return
    onToken(null)
    try {
      window.turnstile.reset(widget.current)
    } catch {
      // الويدجت لسه بيتحمّل
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [resetKey])

  if (!enabled) return null

  return (
    <div className={`turnstile-slot ${failed ? 'failed' : ''}`}>
      <div ref={holder} />
      {failed ? <span className="turnstile-note">التأكيد مش راضي يشتغل. اتأكد من النت وجرّب تاني.</span> : null}
    </div>
  )
}
