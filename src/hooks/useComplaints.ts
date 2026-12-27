import { useCallback, useEffect, useState } from 'react'
import { loadOwnerComplaints, markComplaintRead, type Complaint } from '../lib/complaints'
import { dataSource } from '../data'

/** أي شكوى اتقريت في أي شاشة بتعلّم الباقي يقرا تاني، من غير ما نستنى السؤال الدوري. */
export const COMPLAINTS_CHANGED_EVENT = 'egsoft:complaints-changed'

const announceChange = () => window.dispatchEvent(new CustomEvent(COMPLAINTS_CHANGED_EVENT))

/**
 * صندوق الشكاوى: بيقرا من القاعدة، وبيسأل تاني كل دقيقة عشان الشكاوى الجديدة
 * تبان من غير ما المالك يعمل تحديث بإيده.
 */
export function useComplaintInbox() {
  const [rows, setRows] = useState<Complaint[]>([])
  const [unread, setUnread] = useState(0)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')

  const reload = useCallback(async () => {
    if (dataSource.meta.isDemo) {
      setRows([])
      setUnread(0)
      setLoading(false)
      return
    }
    const result = await loadOwnerComplaints()
    setRows(result.rows)
    setUnread(result.unread)
    setError(result.ok ? '' : (result.error ?? 'تعذر تحميل الشكاوى.'))
    setLoading(false)
  }, [])

  useEffect(() => {
    void reload()
    const timer = window.setInterval(() => void reload(), 60_000)
    const onChange = () => void reload()
    window.addEventListener(COMPLAINTS_CHANGED_EVENT, onChange)
    return () => {
      window.clearInterval(timer)
      window.removeEventListener(COMPLAINTS_CHANGED_EVENT, onChange)
    }
  }, [reload])

  /** تعليم شكوى كمقروءة: بنحدّث الشاشة على طول وبعدها بنقول للباقي. */
  const markRead = useCallback(
    async (id: string) => {
      const row = rows.find((item) => item.id === id)
      if (!row || row.read_at) return
      setRows((current) =>
        current.map((item) => (item.id === id ? { ...item, read_at: new Date().toISOString() } : item))
      )
      setUnread((current) => Math.max(0, current - 1))
      await markComplaintRead(id)
      announceChange()
    },
    [rows]
  )

  return { rows, unread, loading, error, reload, markRead }
}
