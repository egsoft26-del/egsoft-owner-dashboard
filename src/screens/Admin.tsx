import { useState } from 'react'
import { Card, CardHead } from '../components/ui'
import { setShopInstallRequired } from '../lib/install'
import { DevicesCard } from './DevicesCard'

/**
 * صفحة صاحب النظام: إعدادات المنصة والأجهزة.
 * أكواد الاشتراك اتشالت من هنا — الترخيص بقى شغل تطبيق الكاشير نفسه.
 */
export function AdminScreen() {
  const [shopCode, setShopCode] = useState('')
  const [installNote, setInstallNote] = useState('')
  const [installBusy, setInstallBusy] = useState(false)

  const toggleInstall = async (on: boolean) => {
    setInstallBusy(true)
    setInstallNote('')
    const result = await setShopInstallRequired(shopCode, on)
    setInstallBusy(false)
    setInstallNote(
      result.ok
        ? on
          ? 'بقى مطلوب كود تنصيب للمتجر ده: التطبيق مش هيقدر يعمل فرع جديد بكود المتجر لوحده.'
          : 'شرط كود التنصيب اتقفل للمتجر ده. رجع زي الأول.'
        : (result.error ?? 'مقدرناش نغيّر الإعداد.')
    )
  }

  return (
    <div className="stack">
      <Card>
        <CardHead title="شرط كود التنصيب" tag="لكل متجر" />
        <p className="muted small">
          مقفول افتراضيًا: أي متجر بيفضل شغال زي ما هو، والتطبيق يقدر يعمل فرع بكود المتجر لوحده. لما تشغّله لمتجر،
          الفروع لازم تتعمل من لوحة المالك وكل فرع ياخد كود تنصيب لمرة واحدة.
        </p>
        <label className="field">
          كود المتجر
          <input value={shopCode} onChange={(event) => setShopCode(event.target.value)} placeholder="EE0819800E" />
        </label>
        <div className="rowline">
          <button
            type="button"
            className="secondarybtn"
            onClick={() => void toggleInstall(true)}
            disabled={installBusy || !shopCode.trim()}
          >
            شغّل الشرط
          </button>
          <button
            type="button"
            className="secondarybtn"
            onClick={() => void toggleInstall(false)}
            disabled={installBusy || !shopCode.trim()}
          >
            اقفله
          </button>
        </div>
        {installNote ? <div className="notice info">{installNote}</div> : null}
      </Card>

      <DevicesCard />
    </div>
  )
}
