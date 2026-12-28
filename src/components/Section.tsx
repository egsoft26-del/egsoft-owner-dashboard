import type { ReactNode } from 'react'

/**
 * قسم في الصفحة الواحدة. كل الأقسام بنفس العنوان ونفس المسافات، عشان الصفحة
 * تقرا كصفحة واحدة مش كشاشات متلزقة في بعض.
 */
export function Section({
  id,
  title,
  hint,
  actions,
  children
}: {
  id: string
  title: string
  hint?: string
  actions?: ReactNode
  children: ReactNode
}) {
  return (
    <section className="sect" id={id} aria-labelledby={`${id}-title`}>
      <div className="sect-head">
        <div className="sect-title">
          <h2 id={`${id}-title`}>{title}</h2>
          {hint ? <span className="sect-hint">{hint}</span> : null}
        </div>
        {actions ? <div className="sect-actions">{actions}</div> : null}
      </div>
      <div className="sect-body">{children}</div>
    </section>
  )
}
