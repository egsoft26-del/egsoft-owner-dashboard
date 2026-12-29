import { useCallback, useEffect, useRef, useState } from 'react'

/**
 * شرايط أقسام المنيو في الصفحات العامة (منيو الزائر، طلب الصالة، طلب المنيو).
 *
 * الشرايطة هنا زرار بيفلتر القايمة اللي تحت في نفس الصفحة، ومش لينك: أي لينك
 * بيغيّر عنوان الصفحة بيرجّع الزائر للوحة المالك، والعميل مالوش حساب هناك.
 * والصفحة بتعرض قسم واحد بس في المرة، مش كل الأقسام ورا بعض.
 */

/** ارتفاع شريط الشرايط الثابت، عشان القايمة تبدأ تحته مش وراه */
const STICKY_BAR = 56

export function useCategoryFilter(count: number) {
  const [active, setActive] = useState(0)
  const listRef = useRef<HTMLElement | null>(null)

  // لو المنيو اتغيّر والعدد قل، نرجع لأول قسم بدل قسم مش موجود
  useEffect(() => {
    if (active > 0 && active >= count) setActive(0)
  }, [active, count])

  const pick = useCallback((index: number) => {
    setActive(index)
    // نرجّع القايمة لأولها تحت الشرايط، عشان الزائر ما يلاقيش نفسه في نص قسم تاني
    window.requestAnimationFrame(() => {
      const node = listRef.current
      if (!node) return
      const top = node.getBoundingClientRect().top + window.scrollY - STICKY_BAR
      window.scrollTo({ top: Math.max(0, top), behavior: 'smooth' })
    })
  }, [])

  const index = count ? Math.min(active, count - 1) : 0

  return { index, pick, listRef }
}

export function CategoryChips({
  names,
  active,
  onPick
}: {
  names: string[]
  active: number
  onPick: (index: number) => void
}) {
  if (!names.length) return null
  return (
    <nav className="menu-tabs" aria-label="أقسام المنيو">
      {names.map((name, index) => (
        <button
          key={name}
          type="button"
          className={index === active ? 'on' : ''}
          aria-pressed={index === active}
          onClick={() => onPick(index)}
        >
          {name}
        </button>
      ))}
    </nav>
  )
}
