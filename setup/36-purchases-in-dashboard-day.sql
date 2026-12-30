-- ============================================================================
-- EG SOFT — خطوة 36 من 36: egsoft-dashboard-purchases-in-dashboard-day.sql
--
-- الملف الأصلي في المستودع: egsoft-dashboard-purchases-in-dashboard-day.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- المشتريات توصل للوحة المالك كمان، مش للقراءة المباشرة بس
--
-- لوحة المالك بتقرا بدوال الجلسة (dashboard_day / dashboard_days)، مش من الجداول
-- مباشرة. الدالتين دول ما كانوش بيرجّعوا أي مشتريات، فكارت المشتريات وكارت صافي
-- الدرج كانوا بيقولوا «الفرع لسه ما رفعش مشترياته» حتى لما المشتريات تكون مرفوعة.
--
-- الملف ده بيضيف على كل صف مشتريات اليوم:
--   purchases_raw / purchases_other / purchases_total / purchases_lines
-- ولو اليوم مالوش صف مشتريات، الحقول بتبقى null (يعني «مش متاح») مش صفر.
--
-- صافي الدرج في الموقع = المحصل نقدي − إجمالي المشتريات (خامات + غير خامات).
-- مفيش «مدفوع من الدرج» لكل سطر: كل المشتريات بتخرج من الدرج.
-- نفس التوقيع بالظبط، والملف آمن لو اتنفّذ أكتر من مرة.
-- ============================================================================

create or replace function public.dashboard_day(
  p_token      text,
  p_branch_ids uuid[],
  p_date       date
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ids uuid[] := public.dashboard_scoped_branch_ids(p_token, p_branch_ids);
begin
  return coalesce((
    select jsonb_agg(
             to_jsonb(h) || jsonb_build_object(
               'purchases_raw',   pd.raw_total,
               'purchases_other', pd.other_total,
               'purchases_total', pd.total,
               'purchases_lines', pd.lines
             )
             order by h.bucket_hour
           )
    from public.hourly_summaries h
    left join public.purchases_daily pd
      on pd.branch_id = h.branch_id
     and pd.business_date = h.business_date
    where h.branch_id = any(v_ids)
      and h.business_date = p_date
  ), '[]'::jsonb);
end;
$$;

revoke all on function public.dashboard_day(text, uuid[], date) from public;
grant execute on function public.dashboard_day(text, uuid[], date) to anon, authenticated;

create or replace function public.dashboard_days(
  p_token      text,
  p_branch_ids uuid[],
  p_since      date
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ids uuid[] := public.dashboard_scoped_branch_ids(p_token, p_branch_ids);
begin
  return coalesce((
    select jsonb_agg(
             jsonb_build_object(
               'branch_id', d.branch_id,
               'business_date', d.business_date,
               'purchases_raw',   pd.raw_total,
               'purchases_other', pd.other_total,
               'purchases_total', pd.total,
               'purchases_lines', pd.lines
             )
             order by d.business_date desc
           )
    from (
      select distinct h.branch_id, h.business_date
      from public.hourly_summaries h
      where h.branch_id = any(v_ids)
        and h.business_date >= p_since
      order by h.business_date desc
      limit 5000
    ) d
    left join public.purchases_daily pd
      on pd.branch_id = d.branch_id
     and pd.business_date = d.business_date
  ), '[]'::jsonb);
end;
$$;

revoke all on function public.dashboard_days(text, uuid[], date) from public;
grant execute on function public.dashboard_days(text, uuid[], date) to anon, authenticated;
