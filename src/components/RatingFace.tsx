/**
 * وش التقييم مرسوم SVG مش إيموجي.
 * الإيموجي بيتغير شكله من جهاز لجهاز، وفي أجهزة كتير بيطلع مربع فاضي،
 * والوش المربع على صفحة عامة بيبان كأن الصفحة بايظة.
 */
export function RatingFace({ value, size = 26 }: { value: number; size?: number }) {
  const mouth =
    value === 1
      ? 'M12 30c4-6 12-6 16 0'
      : value === 2
        ? 'M12 29c4-4 12-4 16 0'
        : value === 3
          ? 'M12 27h16'
          : value === 4
            ? 'M12 25c4 4 12 4 16 0'
            : 'M11 24c5 9 13 9 18 0'

  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 40 40"
      fill="none"
      stroke="currentColor"
      strokeWidth="2"
      strokeLinecap="round"
      aria-hidden="true"
    >
      <circle cx="20" cy="20" r="16.5" />
      <circle cx="14" cy="16" r="1.9" fill="currentColor" stroke="none" />
      <circle cx="26" cy="16" r="1.9" fill="currentColor" stroke="none" />
      <path d={mouth} />
    </svg>
  )
}
