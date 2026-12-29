-- ============================================================================
-- EG SOFT — خطوة 22 من 31: تفاصيل الأوردر الملغي: طلب المالك وسؤال الجهاز وردّه
--
-- الملف الأصلي في المستودع: egsoft-dashboard-order-detail.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — تفاصيل أوردر ملغي من جهاز الفرع
-- ملف تكميلي. بيتنفّذ بعد egsoft-dashboard-menu-orders.sql (20) و
-- egsoft-dashboard-retention.sql (19). آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) order_detail_requests: طلب المالك لأوردر واحد، والرد اللي رجع من الجهاز
--   2) request_order_detail: الموقع بيطلب أوردر ملغي بالفاتورة واليوم
--   3) claim_order_detail_request: التطبيق بيسأل عن الطلب المستني
--   4) answer_order_detail: التطبيق بيرد بتفاصيل الأوردر من قاعدته
--   5) order_detail_result: الموقع بيقرا الرد
--
-- القواعد اللي الملف ده موجود عشانها:
--   • لوحة المالك بتحفظ ملخص كل ساعة، ومفيش عندها صف لكل أوردر. تفاصيل الأوردر
--     الكاملة (اسم العميل ورقمه وأصنافه) مكانها قاعدة المطعم عند الكاشير،
--     فبتتجاب من الجهاز وقت الطلب ومابتتخزنش على المشروع.
--   • الصف اللي بيرجع من الجهاز بيتمسح أول ما الموقع يقراه — مرة واحدة بس.
--     لو المالك حب يشوفه تاني، بيطلب تاني والجهاز بيرد تاني.
--   • الرد بيتمسح كمان لو الموقع ما قراهوش: أي طلب عدّى وقته (10 دقايق)
--     بيتقفل، وأي صف مقفول أقدم من ساعة بيتشال مع أول طلب على الفرع،
--     والتنظيف اليومي بيرمي الباقي (retention_days = 1).
--   • الطلب نفسه مافيهوش أي حاجة عن العميل: رقم فاتورة ويوم وبس. اللي فيه
--     بيانات عميل هو الرد، وعمره ثواني.
--   • الأوردر اللي فترته اتقفلت وداتاه اتمسحت من الجهاز بيرجع «مش موجود»،
--     والموقع بيقولها صريحة بدل ما يعرض شاشة فاضية.
--
-- اتنفّذ على المشروع الشغال يوم 2026-12-28. أي تغيير هنا لازم يتنفّذ على
-- المشروع كمان، والعكس.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1) الطلبات
--    invoice_ref نص لأن الملخص بيرفع رقم الفاتورة كنص، وساعات بيبقى معرف
--    الأوردر لما الفاتورة ما تكونش اتطبعتش.
-- ----------------------------------------------------------------------------
create table if not exists public.order_detail_requests (
  id            uuid primary key default gen_random_uuid(),
  branch_id     uuid not null references public.branches(id) on delete cascade,
  business_date date not null,
  invoice_ref   text not null,
  status        text not null default 'pending',
  requested_at  timestamptz not null default now(),
  expires_at    timestamptz not null default now() + interval '10 minutes',
  claimed_at    timestamptz,
  claimed_by    text,
  answered_at   timestamptz,
  detail        jsonb,
  note          text,
  constraint order_detail_requests_status_check
    check (status in ('pending', 'answered', 'not_found', 'expired'))
);

create index if not exists order_detail_requests_pending_idx
  on public.order_detail_requests (branch_id, requested_at)
  where status = 'pending';

create index if not exists order_detail_requests_expiry_idx
  on public.order_detail_requests (expires_at);

alter table public.order_detail_requests enable row level security;
-- مفيش أي policy: الجدول بيتقرا ويتكتب من الدوال بس.

comment on table public.order_detail_requests is
  'طلب تفاصيل أوردر ملغي من جهاز الفرع: صف قصير العمر، والرد بيتمسح أول ما الموقع يقراه.';
comment on column public.order_detail_requests.invoice_ref is
  'رقم الفاتورة اللي الملخص رفعه (أو معرف الأوردر لو الفاتورة مااتطبعتش).';
comment on column public.order_detail_requests.detail is
  'تفاصيل الأوردر من قاعدة المطعم. بتتمسح أول ما الموقع يقراها.';

-- التنظيف اليومي: نفس ماكينة egsoft-dashboard-retention.sql. أي صف أقدم من يوم
-- بيتشال، حتى لو الموقع ما قراهوش.
insert into public.maintenance_tables (table_name, time_column, retention_days, notes)
values ('order_detail_requests', 'requested_at', 1, 'cancelled order detail relay rows')
on conflict (table_name) do update
  set time_column    = coalesce(maintenance_tables.time_column, excluded.time_column),
      retention_days = coalesce(maintenance_tables.retention_days, excluded.retention_days);

-- ----------------------------------------------------------------------------
-- 2) الموقع بيطلب أوردر
--    نفس الفرع لازم يكون ضمن جلسة الموقع. الطلب المكرر في أقل من دقيقتين
--    بيرجع نفسه بدل ما يعمل صف جديد كل مرة المالك يدوس.
-- ----------------------------------------------------------------------------
create or replace function public.request_order_detail(
  p_token         text,
  p_branch_id     uuid,
  p_invoice_ref   text,
  p_business_date date
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_ids     uuid[] := public.dashboard_scoped_branch_ids(p_token, array[p_branch_id]);
  v_ref     text := left(btrim(coalesce(p_invoice_ref, '')), 60);
  v_request public.order_detail_requests;
begin
  if not (p_branch_id = any(v_ids)) then
    raise exception 'الفرع مش ضمن الجلسة' using errcode = '28000';
  end if;

  if v_ref = '' then
    return jsonb_build_object('ok', false, 'error', 'رقم الفاتورة ناقص.');
  end if;

  if p_business_date is null then
    return jsonb_build_object('ok', false, 'error', 'يوم التشغيل ناقص.');
  end if;

  -- صفوف خلصت من زمان مالهاش لازمة: الرد اللي فيها بيانات عميل عمره ما يطول.
  delete from public.order_detail_requests r
  where r.branch_id = p_branch_id
    and r.status <> 'pending'
    and r.requested_at < now() - interval '1 hour';

  select * into v_request
  from public.order_detail_requests r
  where r.branch_id = p_branch_id
    and r.invoice_ref = v_ref
    and r.business_date = p_business_date
    and r.status = 'pending'
    and r.expires_at > now()
    and r.requested_at > now() - interval '2 minutes'
  order by r.requested_at desc
  limit 1;

  if not found then
    insert into public.order_detail_requests (branch_id, business_date, invoice_ref)
    values (p_branch_id, p_business_date, v_ref)
    returning * into v_request;
  end if;

  return jsonb_build_object(
    'ok', true,
    'request_id', v_request.id,
    'expires_at', v_request.expires_at
  );
end;
$function$;

revoke all on function public.request_order_detail(text, uuid, text, date) from public;
grant execute on function public.request_order_detail(text, uuid, text, date) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 3) التطبيق بيسأل عن الطلب المستني
--    نفس عقد claim_next_menu_order: رقم الفرع ومفتاحه والجهاز المعتمد.
--    الطلب اللي جهاز سابه من غير رد بيرجع للطابور بعد 90 ثانية.
-- ----------------------------------------------------------------------------
create or replace function public.claim_order_detail_request(
  p_branch_id  uuid,
  p_ingest_key text,
  p_machine_id text default null
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_branch  public.branches;
  v_request public.order_detail_requests;
  v_pending integer;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  update public.order_detail_requests r
     set status = 'expired', detail = null
   where r.branch_id = v_branch.id
     and r.status = 'pending'
     and r.expires_at < now();

  delete from public.order_detail_requests r
  where r.branch_id = v_branch.id
    and r.status <> 'pending'
    and r.requested_at < now() - interval '1 hour';

  select * into v_request
  from public.order_detail_requests r
  where r.branch_id = v_branch.id
    and r.status = 'pending'
    and r.expires_at > now()
    and (r.claimed_at is null or r.claimed_at < now() - interval '90 seconds')
  order by r.requested_at
  limit 1
  for update skip locked;

  if not found then
    select count(*) into v_pending
    from public.order_detail_requests r
    where r.branch_id = v_branch.id and r.status = 'pending' and r.expires_at > now();

    return jsonb_build_object('ok', true, 'request', null, 'pending_count', coalesce(v_pending, 0));
  end if;

  update public.order_detail_requests
     set claimed_at = now()
   where id = v_request.id;

  select count(*) into v_pending
  from public.order_detail_requests r
  where r.branch_id = v_branch.id and r.status = 'pending' and r.expires_at > now();

  return jsonb_build_object(
    'ok', true,
    'pending_count', coalesce(v_pending, 0),
    'request', jsonb_build_object(
      'id', v_request.id,
      'invoice_ref', v_request.invoice_ref,
      'business_date', v_request.business_date,
      'requested_at', v_request.requested_at,
      'expires_at', v_request.expires_at
    )
  );
end;
$function$;

revoke all on function public.claim_order_detail_request(uuid, text, text) from public;
grant execute on function public.claim_order_detail_request(uuid, text, text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 4) رد التطبيق
--    p_found = false معناها إن الأوردر مش موجود في قاعدة الجهاز (فترة اتقفلت
--    وداتاها اتمسحت)، والملاحظة بتتخزن عشان الموقع يقول السبب.
-- ----------------------------------------------------------------------------
create or replace function public.answer_order_detail(
  p_branch_id  uuid,
  p_ingest_key text,
  p_request_id uuid,
  p_found      boolean,
  p_detail     jsonb default null,
  p_note       text default null,
  p_machine_id text default null
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_branch  public.branches;
  v_request public.order_detail_requests;
  v_note    text := nullif(left(btrim(coalesce(p_note, '')), 200), '');
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  select * into v_request
  from public.order_detail_requests r
  where r.id = p_request_id and r.branch_id = v_branch.id
  for update;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'الطلب مش موجود.');
  end if;

  -- رد تاني على نفس الطلب (الجهاز بعت مرتين): الأول هو اللي بيتحسب.
  if v_request.status <> 'pending' then
    return jsonb_build_object('ok', true, 'already', true, 'status', v_request.status);
  end if;

  if v_request.expires_at < now() then
    update public.order_detail_requests set status = 'expired', detail = null where id = v_request.id;
    return jsonb_build_object('ok', false, 'error', 'وقت الطلب فات.', 'status', 'expired');
  end if;

  if p_found and p_detail is not null then
    if pg_column_size(p_detail) > 262144 then
      raise exception 'تفاصيل الأوردر أكبر من المسموح' using errcode = '22000';
    end if;

    update public.order_detail_requests
       set status = 'answered',
           detail = p_detail,
           note = v_note,
           answered_at = now(),
           claimed_at = coalesce(claimed_at, now())
     where id = v_request.id;

    return jsonb_build_object('ok', true, 'status', 'answered');
  end if;

  update public.order_detail_requests
     set status = 'not_found',
         detail = null,
         note = v_note,
         answered_at = now(),
         claimed_at = coalesce(claimed_at, now())
   where id = v_request.id;

  return jsonb_build_object('ok', true, 'status', 'not_found');
end;
$function$;

revoke all on function public.answer_order_detail(uuid, text, uuid, boolean, jsonb, text, text) from public;
grant execute on function public.answer_order_detail(uuid, text, uuid, boolean, jsonb, text, text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 5) الموقع بيقرا الرد
--    الرد بيتمسح في نفس اللحظة اللي بيتقرا فيها: المالك يشوفه مرة، ولو عايزه
--    تاني بيطلب تاني. الصفوف المقفولة (مش موجود / فات وقتها) بتتمسح برضه أول
--    ما الموقع يعرف نتيجتها.
-- ----------------------------------------------------------------------------
create or replace function public.order_detail_result(
  p_token      text,
  p_request_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_ids     uuid[] := public.dashboard_session_branch_ids(p_token);
  v_request public.order_detail_requests;
  v_detail  jsonb;
  v_status  text;
  v_note    text;
begin
  select * into v_request
  from public.order_detail_requests r
  where r.id = p_request_id
  for update;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'الطلب مش موجود.');
  end if;

  if not (v_request.branch_id = any(v_ids)) then
    raise exception 'الفرع مش ضمن الجلسة' using errcode = '28000';
  end if;

  if v_request.status = 'pending' and v_request.expires_at < now() then
    update public.order_detail_requests set status = 'expired', detail = null where id = v_request.id;
    v_request.status := 'expired';
  end if;

  v_status := v_request.status;
  v_detail := v_request.detail;
  v_note   := v_request.note;

  if v_status in ('answered', 'not_found') then
    delete from public.order_detail_requests where id = v_request.id;
  end if;

  return jsonb_build_object(
    'ok', true,
    'status', v_status,
    'detail', case when v_status = 'answered' then v_detail else null end,
    'note', v_note
  );
end;
$function$;

revoke all on function public.order_detail_result(text, uuid) from public;
grant execute on function public.order_detail_result(text, uuid) to anon, authenticated, service_role;
