-- ============================================================================
-- EG SOFT — خطوة 31 من 36: egsoft-dashboard-complaints-session.sql
--
-- الملف الأصلي في المستودع: egsoft-dashboard-complaints-session.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — صندوق الشكاوى بجلسة الموقع
-- ملف تكميلي، آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) dashboard_complaints: نفس صندوق owner_complaints، بس بيتأكد من توكن
--      جلسة الموقع (نفس التوكن اللي بيفتح اللوحة) بدل auth.uid()
--   2) dashboard_complaint_read: تعليم شكوى كمقروءة بنفس التوكن
--
-- القاعدة اللي الملف ده موجود عشانها:
--   المالك بيدخل اللوحة بتوكن جلسة من قاعدة البيانات، مش بجلسة auth.
--   الدوال القديمة كانت بتطلب auth.uid()، فكانت بترجّع «لازم تسجل دخول الأول»
--   لمالك داخل فعلًا. الدوال هنا بتاخد نفس التوكن، وبنفس نطاق الفروع.
-- ============================================================================

create or replace function public.dashboard_complaints(p_token text, p_limit integer default 100)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_limit  integer := least(greatest(coalesce(p_limit, 100), 1), 300);
  v_ids    uuid[];
  v_unread integer;
  v_rows   jsonb;
begin
  v_ids := public.dashboard_session_branch_ids(p_token);
  if v_ids is null or array_length(v_ids, 1) is null then
    return jsonb_build_object('ok', false, 'error', 'الجلسة انتهت، سجّل دخول تاني.');
  end if;

  select count(*) into v_unread
  from public.complaints c
  where c.branch_id = any(v_ids)
    and c.read_at is null;

  select coalesce(jsonb_agg(to_jsonb(t) order by t.created_at desc), '[]'::jsonb) into v_rows
  from (
    select c.id, c.branch_id, coalesce(b.name, '') as branch_name, c.rating, c.reason,
           c.body, c.phone, c.created_at, c.read_at
    from public.complaints c
    join public.branches b on b.id = c.branch_id
    where c.branch_id = any(v_ids)
    order by c.created_at desc
    limit v_limit
  ) t;

  return jsonb_build_object('ok', true, 'unread', v_unread, 'rows', v_rows);
end;
$$;

create or replace function public.dashboard_complaint_read(p_token text, p_complaint_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ids uuid[] := public.dashboard_session_branch_ids(p_token);
  v_ok  boolean := false;
begin
  if v_ids is null or array_length(v_ids, 1) is null then
    return jsonb_build_object('ok', false, 'error', 'الجلسة انتهت، سجّل دخول تاني.');
  end if;

  update public.complaints c
     set read_at = coalesce(c.read_at, now())
   where c.id = p_complaint_id
     and c.branch_id = any(v_ids);
  v_ok := found;

  return jsonb_build_object('ok', v_ok);
end;
$$;

revoke all on function public.dashboard_complaints(text, integer) from public;
revoke all on function public.dashboard_complaint_read(text, uuid) from public;
grant execute on function public.dashboard_complaints(text, integer) to anon, authenticated;
grant execute on function public.dashboard_complaint_read(text, uuid) to anon, authenticated;
