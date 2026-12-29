/**
 * صفحة العميل اللي بتفتح على الجذر: حد كتب الدومين، أو فتح الأيقونة على تليفونه
 * ومفيش عنده طاولة محفوظة. مفيش أي حاجة هنا بتوَدّي للوحة المالك.
 */
export function CustomerHome() {
  return (
    <div className="menu-page">
      <header className="menu-head">
        <h1 className="menu-title">EGSOFT</h1>
        <p className="menu-branch">الطلب من الترابيزة</p>
      </header>
      <main className="menu-shell">
        <section className="home-card">
          <span className="home-mark" aria-hidden="true">
            ▣
          </span>
          <h2>امسح الكود اللي على الترابيزة</h2>
          <p className="menu-note">
            الكود بيفتح منيو المحل، وتطلب من عليه على طول من غير ما تنزّل حاجة.
          </p>
          <p className="menu-note">لو الكود مش معاك، اطلب من اللي في المحل رابط الترابيزة.</p>
        </section>
      </main>
    </div>
  )
}
