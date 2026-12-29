-- ============================================================================
-- EG SOFT — خطوة 6 من 29: طلب الرفع من الموقع، وإعادة تعريف ingest_hourly_summary
--
-- الملف الأصلي في المستودع: egsoft-dashboard-sync.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — إضافة المزامنة (sync)
-- ملف تكميلي للمشروع اللي اتشغّل عليه egsoft-dashboard-schema.sql قبل كده.
-- آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) جدول sync_requests: طلب من المالك للفرع إنه يرفع حالًا
--   2) request_branch_sync: المالك بيسجل الطلب
--   3) claim_sync_request: تطبيق الفرع بيسأل بمفتاحه: في طلب؟
--   4) إعادة تعريف ingest_hourly_summary: يقفل الطلبات المفتوحة بعد الرفع،
--      ويرفض الرفع لو العملة المرسلة مش مطابقة لعملة الفرع
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1) جدول طلبات المزامنة
-- ----------------------------------------------------------------------------
create table if not exists public.sync_requests (
  id            uuid primary key default gen_random_uuid(),
  shop_id       uuid not null references public.shops (id) on delete cascade,
  branch_id     uuid not null references public.branches (id) on delete cascade,
  requested_at  timestamptz not null default now(),
  requested_by  uuid references auth.users (id) on delete set null,
  claimed_at    timestamptz,
  completed_at  timestamptz
);

alter table public.sync_requests enable row level security;

drop policy if exists sync_requests_owner_read on public.sync_requests;
create policy sync_requests_owner_read on public.sync_requests
  for select to authenticated
  using (shop_id in (select public.current_owner_shop_ids()));

-- ----------------------------------------------------------------------------
-- 2) المالك بيطلب من فرع إنه يرفع حالًا
-- ----------------------------------------------------------------------------
create or replace function public.request_branch_sync(p_branch_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid      uuid := auth.uid();
  v_branch   public.branches;
  v_existing public.sync_requests;
  v_new      public.sync_requests;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;

  select b.* into v_branch
  from public.branches b
  join public.shops s on s.id = b.shop_id
  where b.id = p_branch_id
    and s.owner_id = v_uid;

  if not found then
    raise exception 'الفرع ده مش بتاعك' using errcode = '42501';
  end if;

  -- طلب مفتوح من آخر دقيقتين؟ رجّعه بدل ما نكدّس طلبات
  select * into v_existing
  from public.sync_requests r
  where r.branch_id = v_branch.id
    and r.completed_at is null
    and r.requested_at > now() - interval '2 minutes'
  order by r.requested_at desc
  limit 1;

  if found then
    return jsonb_build_object(
      'ok', true,
      'request_id', v_existing.id,
      'requested_at', v_existing.requested_at,
      'reused', true
    );
  end if;

  insert into public.sync_requests (shop_id, branch_id, requested_by)
  values (v_branch.shop_id, v_branch.id, v_uid)
  returning * into v_new;

  -- تنظيف الطلبات القديمة لنفس الفرع
  delete from public.sync_requests
  where branch_id = v_branch.id
    and requested_at < now() - interval '7 days';

  return jsonb_build_object(
    'ok', true,
    'request_id', v_new.id,
    'requested_at', v_new.requested_at,
    'reused', false
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 3) تطبيق الفرع بيسأل: في طلب مزامنة؟
--    بيتنادى بمفتاح الفرع، وبيعلّم الطلب كـ claimed عشان ما يتنفذش مرتين.
-- ----------------------------------------------------------------------------
create or replace function public.claim_sync_request(
  p_branch_id   uuid,
  p_ingest_key  text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch  public.branches;
  v_request public.sync_requests;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  select * into v_request
  from public.sync_requests r
  where r.branch_id = v_branch.id
    and r.completed_at is null
    and (r.claimed_at is null or r.claimed_at < now() - interval '3 minutes')
  order by r.requested_at
  limit 1;

  if not found then
    return jsonb_build_object(
      'requested', false,
      'server_time', now(),
      'last_seen_at', v_branch.last_seen_at
    );
  end if;

  update public.sync_requests
     set claimed_at = now()
   where id = v_request.id;

  return jsonb_build_object(
    'requested', true,
    'request_id', v_request.id,
    'requested_at', v_request.requested_at,
    'server_time', now()
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 4) ingest_hourly_summary بعد إضافة: قفل طلبات المزامنة + التحقق من العملة
-- ----------------------------------------------------------------------------
create or replace function public.ingest_hourly_summary(
  p_branch_id   uuid,
  p_ingest_key  text,
  p_bucket_hour timestamptz,
  p_payload     jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch          public.branches;
  v_date            date;
  v_payload         jsonb := coalesce(p_payload, '{}'::jsonb);
  v_top_items       jsonb;
  v_expenses        jsonb;
  v_returns         jsonb;
  v_expenses_total  numeric(14, 2);
  v_returns_count   integer;
  v_returns_amount  numeric(14, 2);
  v_id              uuid;
  v_currency        text;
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

  -- لو التطبيق بعت عملة، لازم تكون نفس عملة الفرع
  v_currency := upper(coalesce(v_payload ->> 'currency', ''));
  if v_currency <> '' and v_currency <> v_branch.currency then
    raise exception 'العملة المرسلة (%) مش عملة الفرع (%)', v_currency, v_branch.currency
      using errcode = '22000';
  end if;

  v_top_items := case when jsonb_typeof(v_payload -> 'top_items') = 'array'
                      then v_payload -> 'top_items' else '[]'::jsonb end;
  v_expenses  := case when jsonb_typeof(v_payload -> 'expenses') = 'array'
                      then v_payload -> 'expenses' else '[]'::jsonb end;
  v_returns   := case when jsonb_typeof(v_payload -> 'returns') = 'array'
                      then v_payload -> 'returns' else '[]'::jsonb end;

  v_expenses_total := coalesce(
    nullif(v_payload ->> 'expenses_total', '')::numeric,
    (select coalesce(sum((e ->> 'amount')::numeric), 0) from jsonb_array_elements(v_expenses) e),
    0
  );

  v_returns_count := coalesce(
    nullif(v_payload ->> 'returns_count', '')::integer,
    jsonb_array_length(v_returns)
  );

  v_returns_amount := coalesce(
    nullif(v_payload ->> 'returns_amount', '')::numeric,
    (select coalesce(sum((r ->> 'amount')::numeric), 0) from jsonb_array_elements(v_returns) r),
    0
  );

  v_date := coalesce(
    nullif(v_payload ->> 'business_date', '')::date,
    (coalesce(p_bucket_hour, now()) at time zone v_branch.timezone)::date
  );

  insert into public.hourly_summaries as s (
    shop_id, branch_id, bucket_hour, business_date,
    sales_total, orders_count,
    cash_total, card_total, wallet_total,
    cancelled_orders, cancelled_amount, open_tables, running_delivery,
    top_items, expenses, expenses_total,
    returns_count, returns_amount, returns_items,
    payload, updated_at
  )
  values (
    v_branch.shop_id, v_branch.id, p_bucket_hour, v_date,
    coalesce(nullif(v_payload ->> 'sales_total', '')::numeric, 0),
    coalesce(nullif(v_payload ->> 'orders_count', '')::integer, 0),
    coalesce(nullif(v_payload #>> '{payments,cash}', '')::numeric, 0),
    coalesce(nullif(v_payload #>> '{payments,card}', '')::numeric, 0),
    coalesce(nullif(v_payload #>> '{payments,wallet}', '')::numeric, 0),
    coalesce(nullif(v_payload ->> 'cancelled_orders', '')::integer, 0),
    coalesce(nullif(v_payload ->> 'cancelled_amount', '')::numeric, 0),
    coalesce(nullif(v_payload ->> 'open_tables', '')::integer, 0),
    coalesce(nullif(v_payload ->> 'running_delivery', '')::integer, 0),
    v_top_items, v_expenses, v_expenses_total,
    v_returns_count, v_returns_amount, v_returns,
    v_payload, now()
  )
  on conflict (branch_id, bucket_hour) do update set
    shop_id          = excluded.shop_id,
    business_date    = excluded.business_date,
    sales_total      = excluded.sales_total,
    orders_count     = excluded.orders_count,
    cash_total       = excluded.cash_total,
    card_total       = excluded.card_total,
    wallet_total     = excluded.wallet_total,
    cancelled_orders = excluded.cancelled_orders,
    cancelled_amount = excluded.cancelled_amount,
    open_tables      = excluded.open_tables,
    running_delivery = excluded.running_delivery,
    top_items        = excluded.top_items,
    expenses         = excluded.expenses,
    expenses_total   = excluded.expenses_total,
    returns_count    = excluded.returns_count,
    returns_amount   = excluded.returns_amount,
    returns_items    = excluded.returns_items,
    payload          = excluded.payload,
    updated_at       = now()
  returning s.id into v_id;

  update public.branches
     set last_seen_at = now()
   where id = v_branch.id;

  -- الرفع ده بيقفل أي طلب مزامنة مفتوح للفرع
  update public.sync_requests
     set completed_at = now()
   where branch_id = v_branch.id
     and completed_at is null;

  return jsonb_build_object(
    'ok', true,
    'summary_id', v_id,
    'branch_id', v_branch.id,
    'business_date', v_date,
    'bucket_hour', p_bucket_hour
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 5) الفهارس والصلاحيات
-- ----------------------------------------------------------------------------
create index if not exists sync_requests_branch_open_idx
  on public.sync_requests (branch_id, requested_at desc)
  where completed_at is null;

create index if not exists sync_requests_shop_idx
  on public.sync_requests (shop_id, requested_at desc);

revoke all on public.sync_requests from anon;
revoke insert, update, delete, truncate, references, trigger on public.sync_requests from authenticated;
grant select on public.sync_requests to authenticated;

revoke all on function public.request_branch_sync(uuid) from public;
revoke all on function public.request_branch_sync(uuid) from anon;
grant execute on function public.request_branch_sync(uuid) to authenticated;

revoke all on function public.claim_sync_request(uuid, text) from public;
grant execute on function public.claim_sync_request(uuid, text) to anon, authenticated;

revoke all on function public.ingest_hourly_summary(uuid, text, timestamptz, jsonb) from public;
grant execute on function public.ingest_hourly_summary(uuid, text, timestamptz, jsonb) to anon, authenticated;

-- ----------------------------------------------------------------------------
-- 6) تحقق
-- ----------------------------------------------------------------------------
do $$
declare
  v_ok integer;
begin
  select count(*) into v_ok
  from information_schema.tables
  where table_schema = 'public' and table_name = 'sync_requests';
  raise notice 'sync_requests: %', case when v_ok = 1 then 'جاهز' else 'ناقص' end;
  raise notice 'الدوال: request_branch_sync / claim_sync_request / ingest_hourly_summary';
end;
$$;
