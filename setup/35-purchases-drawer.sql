-- ============================================================================
-- EG SOFT — خطوة 35 من 36: egsoft-dashboard-purchases-drawer.sql
--
-- الملف الأصلي في المستودع: egsoft-dashboard-purchases-drawer.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- المشتريات: اللي اتدفع من الدرج
--
-- شاشة الملخص في الموقع بتعرض «صافي الدرج» = المحصل نقدي − المشتريات المدفوعة من الدرج،
-- فالرفع بيقول لكل مشترى هل اتدفع من الدرج ولا لأ. الملف آمن لو اتنفّذ أكتر من مرة.
-- ============================================================================

alter table public.purchases add column if not exists paid_from_drawer boolean not null default true;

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
       quantity, unit_price, total, supplier, notes, paid_from_drawer, machine_id, updated_at)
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
       coalesce((v_row ->> 'paid_from_drawer')::boolean, true),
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
      paid_from_drawer = excluded.paid_from_drawer,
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


-- نفس الـview القديم بزيادة عمود واحد في الآخر (ترتيب الأعمدة القديمة ما بيتغيرش).
create or replace view public.purchases_daily as
select
  p.branch_id,
  p.business_date,
  count(*)                                                        as lines,
  coalesce(sum(p.total) filter (where p.kind = 'raw'), 0)         as raw_total,
  coalesce(sum(p.total) filter (where p.kind = 'other'), 0)       as other_total,
  coalesce(sum(p.total), 0)                                       as total,
  max(p.updated_at)                                               as updated_at,
  coalesce(sum(p.total) filter (where p.paid_from_drawer), 0)     as cash_total
from public.purchases p
group by p.branch_id, p.business_date;

revoke all on public.purchases_daily from anon;
grant select on public.purchases_daily to authenticated;
