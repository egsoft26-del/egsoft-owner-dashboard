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

export interface GridCell {
  label: string
  value: string
  note?: string
}

/**
 * ورقة ترابيزات: تلاتة في العرض، 12 مكان في الصفحة (يعني عشر ترابيزات بتطلع
 * في صفحة واحدة). اسم الترابيزة فوق الكود، عشان القص واللزق يبقى سهل.
 */
export function TablesPrintSheet({ cells, perPage = 12 }: { cells: GridCell[]; perPage?: number }) {
  const pages: GridCell[][] = []
  for (let i = 0; i < cells.length; i += perPage) pages.push(cells.slice(i, i + perPage))

  return (
    <div className="printarea">
      {pages.map((page, index) => (
        <div className="pg-page" key={index}>
          <div className="pg-grid">
            {page.map((cell) => (
              <div className="pg-cell" key={cell.value}>
                <div className="pg-label">{cell.label}</div>
                <div className="pg-qr">
                  <QRCodeSVG value={cell.value} size={160} level="M" marginSize={1} />
                </div>
                <div className="pg-line">امسح الكود واطلب</div>
                {cell.note ? <div className="pg-branch">{cell.note}</div> : null}
              </div>
            ))}
          </div>
        </div>
      ))}
    </div>
  )
}
