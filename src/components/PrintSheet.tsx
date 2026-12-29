import { QRCodeSVG } from 'qrcode.react'

/** ورقة طباعة واحدة: عنوان كبير، كود كبير، وسطر تحت. بتظهر بس وقت الطباعة. */
export function PrintSheet({ title, value, line }: { title: string; value: string; line: string }) {
  return (
    <div className="printarea">
      <div className="prints">
        <div className="print-name">{title}</div>
        <div className="print-qr">
          <QRCodeSVG value={value} size={520} level="M" marginSize={2} />
        </div>
        <div className="print-line">{line}</div>
        <div className="print-url">{value}</div>
      </div>
    </div>
  )
}
