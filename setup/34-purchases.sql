-- ============================================================================
-- EG SOFT — خطوة 34 من 34: egsoft-dashboard-purchases.sql
--
-- الملف الأصلي في المستودع: egsoft-dashboard-purchases.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — مشتريات المحل على الموقع
-- Supabase → SQL Editor → New query → الصق الملف كله → Run
--
-- آمن لو اتنفّذ أكتر من مرة: كل أمر فيه if not exists / create or replace.
-- بيتنفّذ بعد egsoft-dashboard-security-hardening.sql (آخر ملف في الترتيب).
--
-- اللي بيعمله:
--   1) جدول public.purchases: سطر لكل بند مشترى، مربوط بالفرع وبيوم العمل.
--      source_id هو رقم أمر الشراء في البرنامج، فلو البرنامج رفع نفس السجل تاني
--      السطر بيتحدّث مكانه (مش بيتكرر) — نفس فكرة الرفع بتاعت الملخص الساعي.
--   2) دالة push_purchases: تطبيق الفرع بيرفع بيها بمفتاح الفرع، زي باقي دوال الرفع.
--   3) view purchases_daily: مجموع اليوم مقسوم خامات / غير خامات، وده اللي بوكس
--      المشتريات في الموقع بيقرا منه.
--   4) RLS: المالك بيقرا فروعه بس، مفيش أي كتابة من الموقع.
--
-- مفيش أي حذف لبيانات محلية: الملف ده بيخص نسخة الموقع بس.
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- 1) جدول المشتريات
-- ----------------------------------------------------------------------------
create table if not exists public.purchases (
  id            uuid primary key default gen_random_uuid(),
  branch_id     uuid not null references public.branches(id) on delete cascade,
  -- رقم أمر الشراء في برنامج الفرع: هو اللي بيمنع التكرار وقت الرفع
  source_id     text not null,
  business_date date not null,
  purchase_date date not null,
  kind          text not null default 'raw',
  item_name     text not null,
  unit          text,
  quantity      numeric(14,3) not null default 0,
  unit_price    numeric(14,2) not null default 0,
  total         numeric(14,2) not null default 0,
  supplier      text,
  notes         text,
  machine_id    text,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  constraint purchases_kind_check check (kind in ('raw', 'other')),
  constraint purchases_unique_source unique (branch_id, source_id)
);

create index if not exists purchases_branch_date_idx
  on public.purchases (branch_id, business_date desc);

-- عمود النوع لو الجدول كان موجود من نسخة قديمة
alter table public.purchases add column if not exists kind text default 'raw' not null;

alter table public.purchases enable row level security;

-- المالك بيقرا مشتريات فروعه بس. مفيش سياسة كتابة: الرفع بيحصل من الدالة تحت.
drop policy if exists purchases_owner_read on public.purchases;
create policy purchases_owner_read on public.purchases
  for select to authenticated
  using (branch_id in (select public.current_owner_branch_ids()));

revoke all on public.purchases from anon;
grant select on public.purchases to authenticated;

-- ----------------------------------------------------------------------------
-- 2) الرفع من تطبيق الفرع
--    p_rows: مصفوفة بنود، كل بند فيه:
--    { "source_id": "...", "business_date": "2026-12-30", "purchase_date": "2026-12-30",
--      "kind": "raw" | "other", "item_name": "لحمة", "unit": "كيلو",
--      "quantity": 5, "unit_price": 100, "total": 500,
--      "supplier": "..." , "notes": "..." }
--    p_replace_date: لو true، أي بند قديم في نفس يوم العمل مش موجود في الرفع بيتشال
--    (بيستخدم وقت إقفال اليوم عشان اليوم يبقى نهائي).
-- ----------------------------------------------------------------------------
create or replace function public.push_purchases(
  p_branch_id      uuid,
  p_ingest_key     text,
  p_rows           jsonb,
  p_machine_id     text default null,
  p_replace_date   boolean default false,
  p_business_date  date default null
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_branch   public.branches;
  v_rows     jsonb := coalesce(p_rows, '[]'::jsonb);
  v_row      jsonb;
  v_dates    date[] := array[]::date[];
  v_written  integer := 0;
  v_removed  integer := 0;
begin
  if p_branch_id is null or coalesce(p_ingest_key, '') = '' then
    raise exception 'branch_id و ingest_key مطلوبين';
  end if;

  select * into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  for v_row in select * from jsonb_array_elements(v_rows) loop
    if coalesce(v_row ->> 'source_id', '') = '' or coalesce(v_row ->> 'business_date', '') = '' then
      raise exception 'كل بند لازم يكون فيه source_id و business_date';
    end if;

    insert into public.purchases
      (branch_id, source_id, business_date, purchase_date, kind, item_name, unit,
       quantity, unit_price, total, supplier, notes, machine_id, updated_at)
    values
      (v_branch.id,
       v_row ->> 'source_id',
       (v_row ->> 'business_date')::date,
       coalesce((v_row ->> 'purchase_date')::date, (v_row ->> 'business_date')::date),
       case when v_row ->> 'kind' = 'other' then 'other' else 'raw' end,
       coalesce(v_row ->> 'item_name', 'بند'),
       v_row ->> 'unit',
       coalesce((v_row ->> 'quantity')::numeric, 0),
       coalesce((v_row ->> 'unit_price')::numeric, 0),
       coalesce((v_row ->> 'total')::numeric,
                coalesce((v_row ->> 'quantity')::numeric, 0) * coalesce((v_row ->> 'unit_price')::numeric, 0)),
       v_row ->> 'supplier',
       v_row ->> 'notes',
       p_machine_id,
       now())
    on conflict (branch_id, source_id) do update set
      business_date = excluded.business_date,
      purchase_date = excluded.purchase_date,
      kind          = excluded.kind,
      item_name     = excluded.item_name,
      unit          = excluded.unit,
      quantity      = excluded.quantity,
      unit_price    = excluded.unit_price,
      total         = excluded.total,
      supplier      = excluded.supplier,
      notes         = excluded.notes,
      machine_id    = excluded.machine_id,
      updated_at    = now();

    v_written := v_written + 1;
    if not ((v_row ->> 'business_date')::date = any(v_dates)) then
      v_dates := v_dates || (v_row ->> 'business_date')::date;
    end if;
  end loop;

  -- إقفال اليوم: اليوم بيبقى نهائي، فأي بند مش موجود في الرفع بيتشال.
  -- تاريخ اليوم بيتبعت صريح عشان لو مفيش أي بند (كل المشتريات اتشالت) اليوم يفضل يتنضّف.
  if p_business_date is not null and not (p_business_date = any(v_dates)) then
    v_dates := v_dates || p_business_date;
  end if;
  if p_replace_date and array_length(v_dates, 1) is not null then
    delete from public.purchases p
    where p.branch_id = v_branch.id
      and p.business_date = any(v_dates)
      and not exists (
        select 1 from jsonb_array_elements(v_rows) r
        where r ->> 'source_id' = p.source_id
      );
    get diagnostics v_removed = row_count;
  end if;

  return jsonb_build_object('ok', true, 'written', v_written, 'removed', v_removed);
end;
$$;

revoke all on function public.push_purchases(uuid, text, jsonb, text, boolean, date) from public;
grant execute on function public.push_purchases(uuid, text, jsonb, text, boolean, date) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 3) مجموع اليوم: اللي بوكس المشتريات في الموقع بيقراه
-- ----------------------------------------------------------------------------
create or replace view public.purchases_daily as
select
  p.branch_id,
  p.business_date,
  count(*)                                                        as lines,
  coalesce(sum(p.total) filter (where p.kind = 'raw'), 0)         as raw_total,
  coalesce(sum(p.total) filter (where p.kind = 'other'), 0)       as other_total,
  coalesce(sum(p.total), 0)                                       as total,
  max(p.updated_at)                                               as updated_at
from public.purchases p
group by p.branch_id, p.business_date;

revoke all on public.purchases_daily from anon;
grant select on public.purchases_daily to authenticated;

commit;

-- ----------------------------------------------------------------------------
-- اللي هيحصل بعد التنفيذ:
--   • التطبيق بيرفع بنود المشتريات بـ push_purchases، ونفس source_id بيتحدّث مكانه.
--   • الموقع بيقرا purchases_daily لليوم اللي مختاره، ولو اليوم مش موجود خالص
--     (اتشال بقاعدة المساحة/الاحتفاظ) بيعرض «البيانات غير متاحة — راجع الجهاز
--     الرئيسي في المحل» بدل ما يعرض صفر.
-- ----------------------------------------------------------------------------
