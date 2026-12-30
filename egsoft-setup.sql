-- ============================================================================
-- EG SOFT — إعداد مشروع Supabase كامل من الصفر
--
-- الملف ده بيبني قاعدة بيانات الموقع كاملة على مشروع Supabase فاضي:
-- الجداول، والدوال، وسياسات الحماية (RLS)، والإعدادات بقيمها الافتراضية.
--
-- طريقة الاستخدام (مرة واحدة على مشروع فاضي):
--   1. افتح مشروع Supabase → SQL Editor → New query.
--   2. الصق الملف كله زي ما هو، واضغط Run.
--   3. استنى لحد ما يخلص (حوالي 20-40 ثانية)، وبعدها مفيش أي خطوة تانية.
--   4. بعد كده اربط الموقع بالتطبيق: الموقع بياخد رابط المشروع والمفتاح المنشور،
--      والتطبيق بياخد نفس الحاجتين من ملف الإعداد أو من شاشة أول تشغيل.
--
-- ملاحظات:
--   • الملف آمن لو اتنفّذ تاني: بيستخدم if not exists / create or replace.
--     الاستثناء الوحيد هو أول جزء (الجداول الأساسية) اللي مصمم لمشروع فاضي.
--   • المفتاح اللي الموقع والتطبيق بيستخدموه هو المفتاح المنشور (publishable/anon) بس.
--     مفيش أي مفتاح خدمة (service_role) في الموقع ولا في التطبيق.
--   • الحاجتين اللي كل مشروع بيظبطهم بنفسه (اختياري):
--       - إيميل إدارة المنصة في platform_admins (اللي بيشوف كل المتاجر ويصدر أكواد الاشتراك).
--       - سر توقيع أكواد الاشتراك في signing_secrets باسم subscription_v1 — الملف بيعمله
--         بقيمة عشوائية لو مش موجود، وتقدر تقراها من الجدول وقت ما تحتاجها.
--     من غيرهم الموقع شغال عادي، بس لوحة المنصة وأكواد الاشتراك ما بيشتغلوش.
--
-- الملف ده متولّد من 36 ملف في المستودع بنفس ترتيب README.
-- متعدّلوش بإيدك: عدّل الملف الأصلي وبعدها شغّل npm run build:setup-sql.
-- ============================================================================

-- pgcrypto: الدوال بتستخدم extensions.crypt و extensions.digest. موجود على Supabase،
-- والسطرين دول بيضمنوه لو المشروع جديد تمامًا (المخطط الأول، وبعده الامتداد جواه).
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;


-- ============================================================================
-- [1/36] egsoft-dashboard-schema.sql
-- الجداول الأساسية: shops، branches، hourly_summaries، staff، attendance
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — قاعدة البيانات الكاملة
-- Supabase → SQL Editor → New query → الصق الملف كله → Run
--
-- الملف آمن لو اتنفّذ أكتر من مرة: if not exists / create or replace /
-- drop policy if exists. مكتوب لمشروع جديد فاضي.
--
-- اللي بيعمله بالترتيب:
--   1) shops / branches / hourly_summaries / staff / attendance
--   2) RLS: المالك بيقرا متجره وفروعه وملخصاته وبس، ومفيش أي كتابة من الموقع
--   3) دالة رفع ملخص الساعة من تطبيق الفرع بمفتاح الفرع (SECURITY DEFINER)
--   4) دالة رفع الحضور من تطبيق الفرع بنفس المفتاح
--   5) دالتين للمالك: إنشاء المتجر وأول فرع، وإضافة فرع جديد
--   6) الفهارس
-- ============================================================================

-- ============================================================================
-- 0) الامتدادات اللي الملفات الجاية بتستخدمها
-- ============================================================================
-- على Supabase الاتنين متاحين وبيتفعّلوا من هنا. لو القاعدة مش عليها الامتدادات
-- (نسخة محلية مثلًا) بنكمّل من غيرهم: الجداول والدوال بتتعمل عادي، والوظايف
-- المجدولة بتتخطى بهدوء لحد ما الامتداد يتفعّل.
do $$
begin
  begin
    create extension if not exists pg_cron;
  exception when others then
    raise notice 'pg_cron مش متاح على القاعدة دي: الوظايف المجدولة هتتخطى.';
  end;
  begin
    create extension if not exists pg_net;
  exception when others then
    raise notice 'pg_net مش متاح على القاعدة دي: إشعارات Push هتشتغل لما الامتداد يتفعّل.';
  end;
end $$;

-- ============================================================================
-- 1) الجداول
-- ============================================================================

-- المتجر: مالك واحد لكل متجر
create table if not exists public.shops (
  id          uuid primary key default gen_random_uuid(),
  name        text not null,
  owner_id    uuid not null references auth.users (id) on delete cascade,
  created_at  timestamptz not null default now(),
  constraint shops_owner_unique unique (owner_id)
);

-- الفروع: العملة والمفتاح اللي تطبيق الفرع بيرفع بيه
create table if not exists public.branches (
  id            uuid primary key default gen_random_uuid(),
  shop_id       uuid not null references public.shops (id) on delete cascade,
  name          text not null,
  code          text,
  currency      text not null default 'EGP' check (currency in ('EGP', 'SAR')),
  timezone      text not null default 'Africa/Cairo',
  opens_at      time not null default '10:00',
  closes_at     time not null default '02:00',
  ingest_key    text not null default (
                  replace(gen_random_uuid()::text, '-', '') ||
                  replace(gen_random_uuid()::text, '-', '')
                ),
  created_at    timestamptz not null default now(),
  last_seen_at  timestamptz,
  constraint branches_shop_code_unique unique (shop_id, code)
);

-- مواعيد الفتح والقفل (لو الجدول موجود من نسخة قديمة من الملف)
alter table public.branches add column if not exists opens_at  time not null default '10:00';
alter table public.branches add column if not exists closes_at time not null default '02:00';

-- ملخص كل ساعة لكل فرع: ده اللي الموقع بيقرا منه
create table if not exists public.hourly_summaries (
  id                uuid primary key default gen_random_uuid(),
  shop_id           uuid not null references public.shops (id) on delete cascade,
  branch_id         uuid not null references public.branches (id) on delete cascade,
  bucket_hour       timestamptz not null,
  business_date     date not null,

  sales_total       numeric(14, 2) not null default 0,
  orders_count      integer not null default 0,
  avg_order         numeric(14, 2) generated always as (
                      case when orders_count > 0
                        then round(sales_total / orders_count, 2)
                        else 0
                      end
                    ) stored,

  cash_total        numeric(14, 2) not null default 0,
  card_total        numeric(14, 2) not null default 0,
  wallet_total      numeric(14, 2) not null default 0,

  cancelled_orders  integer not null default 0,
  cancelled_amount  numeric(14, 2) not null default 0,
  open_tables       integer not null default 0,
  running_delivery  integer not null default 0,

  top_items         jsonb not null default '[]'::jsonb,
  expenses          jsonb not null default '[]'::jsonb,
  expenses_total    numeric(14, 2) not null default 0,
  returns_count     integer not null default 0,
  returns_amount    numeric(14, 2) not null default 0,
  returns_items     jsonb not null default '[]'::jsonb,

  payload           jsonb,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),

  constraint hourly_summaries_branch_hour_unique unique (branch_id, bucket_hour)
);

-- الموظفين
create table if not exists public.staff (
  id          uuid primary key default gen_random_uuid(),
  shop_id     uuid not null references public.shops (id) on delete cascade,
  branch_id   uuid references public.branches (id) on delete set null,
  name        text not null,
  role        text,
  is_active   boolean not null default true,
  created_at  timestamptz not null default now()
);

-- الحضور: التاريخ متخزن، والموقع بيقرا تاريخ اليوم بس
create table if not exists public.attendance (
  id            uuid primary key default gen_random_uuid(),
  shop_id       uuid not null references public.shops (id) on delete cascade,
  branch_id     uuid references public.branches (id) on delete set null,
  staff_id      uuid not null references public.staff (id) on delete cascade,
  work_date     date not null,
  check_in_at   timestamptz,
  check_out_at  timestamptz,
  status        text not null default 'present',
  late_minutes  integer not null default 0,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  constraint attendance_staff_day_unique unique (staff_id, work_date)
);

-- ============================================================================
-- 2) RLS: قراءة للمالك بس، ومفيش أي كتابة من الموقع
-- ============================================================================

alter table public.shops            enable row level security;
alter table public.branches         enable row level security;
alter table public.hourly_summaries enable row level security;
alter table public.staff            enable row level security;
alter table public.attendance       enable row level security;

-- المتاجر اللي المستخدم الحالي مالكها (بدون استعلام دائري على RLS)
-- حارس: نسخة واحدة بس من public.current_owner_shop_ids بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'current_owner_shop_ids'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.current_owner_shop_ids()
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  select s.id from public.shops s where s.owner_id = auth.uid()
$$;

drop policy if exists shops_owner_read on public.shops;
create policy shops_owner_read on public.shops
  for select to authenticated
  using (owner_id = auth.uid());

drop policy if exists branches_owner_read on public.branches;
create policy branches_owner_read on public.branches
  for select to authenticated
  using (shop_id in (select public.current_owner_shop_ids()));

drop policy if exists summaries_owner_read on public.hourly_summaries;
create policy summaries_owner_read on public.hourly_summaries
  for select to authenticated
  using (shop_id in (select public.current_owner_shop_ids()));

drop policy if exists staff_owner_read on public.staff;
create policy staff_owner_read on public.staff
  for select to authenticated
  using (shop_id in (select public.current_owner_shop_ids()));

drop policy if exists attendance_owner_read on public.attendance;
create policy attendance_owner_read on public.attendance
  for select to authenticated
  using (shop_id in (select public.current_owner_shop_ids()));

-- مفيش policy للكتابة عن قصد: الجداول دي بتتكتب من الدوال تحت بس.

-- ============================================================================
-- 3) رفع ملخص الساعة من تطبيق الفرع
--    بيتنادى بمفتاح الفرع (anon key + branch_id + ingest_key)، ومحتاج معرفة
--    المفتاح نفسه؛ الـ anon key لوحده ما بيكتبش أي حاجة.
-- ============================================================================

-- حارس: نسخة واحدة بس من public.ingest_hourly_summary بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','timestamp with time zone','jsonb'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'ingest_hourly_summary'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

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

  return jsonb_build_object(
    'ok', true,
    'summary_id', v_id,
    'branch_id', v_branch.id,
    'business_date', v_date,
    'bucket_hour', p_bucket_hour
  );
end;
$$;

-- ============================================================================
-- 4) رفع الحضور من تطبيق الفرع (نفس مفتاح الفرع)
--    p_staff:     [{"external_id":"123","name":"أحمد","role":"كاشير"}]
--    p_attendance:[{"external_id":"123","check_in_at":"...","check_out_at":null,
--                   "status":"present","late_minutes":0}]
--    الـ external_id هو رقم الموظف في تطبيق الفرع؛ بيتحوّل لصف في staff مرة واحدة.
-- ============================================================================

-- حارس: نسخة واحدة بس من public.ingest_attendance بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','date','jsonb','jsonb'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'ingest_attendance'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.ingest_attendance(
  p_branch_id   uuid,
  p_ingest_key  text,
  p_work_date   date,
  p_staff       jsonb,
  p_attendance  jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch   public.branches;
  v_date     date := coalesce(p_work_date, (now() at time zone 'Africa/Cairo')::date);
  v_row      jsonb;
  v_ext      text;
  v_staff_id uuid;
  v_saved    integer := 0;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  -- 1) تسجيل الموظفين (لو مش موجودين)
  for v_row in select * from jsonb_array_elements(coalesce(p_staff, '[]'::jsonb))
  loop
    v_ext := coalesce(v_row ->> 'external_id', v_row ->> 'id', v_row ->> 'name');
    continue when coalesce(v_ext, '') = '';

    insert into public.staff (shop_id, branch_id, name, role, is_active)
    select v_branch.shop_id, v_branch.id, coalesce(v_row ->> 'name', 'موظف'), v_row ->> 'role', true
    where not exists (
      select 1 from public.staff st
      where st.shop_id = v_branch.shop_id
        and st.branch_id = v_branch.id
        and st.name = coalesce(v_row ->> 'name', 'موظف')
    );
  end loop;

  -- 2) تسجيل الحضور
  for v_row in select * from jsonb_array_elements(coalesce(p_attendance, '[]'::jsonb))
  loop
    select st.id into v_staff_id
    from public.staff st
    where st.shop_id = v_branch.shop_id
      and st.branch_id = v_branch.id
      and st.name = coalesce(v_row ->> 'name', '')
    limit 1;

    continue when v_staff_id is null;

    insert into public.attendance as a (
      shop_id, branch_id, staff_id, work_date,
      check_in_at, check_out_at, status, late_minutes, updated_at
    )
    values (
      v_branch.shop_id, v_branch.id, v_staff_id, v_date,
      nullif(v_row ->> 'check_in_at', '')::timestamptz,
      nullif(v_row ->> 'check_out_at', '')::timestamptz,
      coalesce(nullif(v_row ->> 'status', ''), 'present'),
      coalesce(nullif(v_row ->> 'late_minutes', '')::integer, 0),
      now()
    )
    on conflict (staff_id, work_date) do update set
      check_in_at  = excluded.check_in_at,
      check_out_at = excluded.check_out_at,
      status       = excluded.status,
      late_minutes = excluded.late_minutes,
      updated_at   = now();

    v_saved := v_saved + 1;
  end loop;

  update public.branches set last_seen_at = now() where id = v_branch.id;

  return jsonb_build_object('ok', true, 'work_date', v_date, 'rows', v_saved);
end;
$$;

-- ============================================================================
-- 5) دوال المالك
-- ============================================================================

-- إنشاء المتجر وأول فرع (أو إرجاع الموجود لو المتجر موجود بالفعل)
-- حارس: نسخة واحدة بس من public.create_shop_with_branch بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text','text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'create_shop_with_branch'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.create_shop_with_branch(
  p_shop_name   text,
  p_branch_name text,
  p_branch_code text default null,
  p_currency    text default 'EGP',
  p_timezone    text default 'Africa/Cairo'
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := auth.uid();
  v_shop    public.shops;
  v_branch  public.branches;
  v_cur     text := upper(coalesce(nullif(trim(p_currency), ''), 'EGP'));
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;
  if coalesce(trim(p_shop_name), '') = '' or coalesce(trim(p_branch_name), '') = '' then
    raise exception 'اسم المتجر واسم الفرع مطلوبين';
  end if;
  if v_cur not in ('EGP', 'SAR') then
    raise exception 'العملة لازم تكون EGP أو SAR';
  end if;

  select * into v_shop from public.shops s where s.owner_id = v_uid;
  if not found then
    insert into public.shops (name, owner_id)
    values (trim(p_shop_name), v_uid)
    returning * into v_shop;
  end if;

  select * into v_branch
  from public.branches b
  where b.shop_id = v_shop.id
  order by b.created_at
  limit 1;

  if not found then
    insert into public.branches (shop_id, name, code, currency, timezone)
    values (
      v_shop.id,
      trim(p_branch_name),
      nullif(trim(coalesce(p_branch_code, '')), ''),
      v_cur,
      coalesce(nullif(trim(p_timezone), ''), 'Africa/Cairo')
    )
    returning * into v_branch;
  end if;

  return jsonb_build_object(
    'shop_id', v_shop.id,
    'shop_name', v_shop.name,
    'branch_id', v_branch.id,
    'branch_name', v_branch.name,
    'currency', v_branch.currency,
    'ingest_key', v_branch.ingest_key
  );
end;
$$;

-- إضافة فرع جديد لمتجر موجود
-- حارس: نسخة واحدة بس من public.add_branch بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'add_branch'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.add_branch(
  p_shop_id     uuid,
  p_branch_name text,
  p_branch_code text default null,
  p_currency    text default 'EGP',
  p_timezone    text default 'Africa/Cairo'
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_cur    text := upper(coalesce(nullif(trim(p_currency), ''), 'EGP'));
  v_branch public.branches;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;
  if not exists (select 1 from public.shops s where s.id = p_shop_id and s.owner_id = v_uid) then
    raise exception 'المتجر ده مش بتاعك' using errcode = '42501';
  end if;
  if coalesce(trim(p_branch_name), '') = '' then
    raise exception 'اسم الفرع مطلوب';
  end if;
  if v_cur not in ('EGP', 'SAR') then
    raise exception 'العملة لازم تكون EGP أو SAR';
  end if;

  insert into public.branches (shop_id, name, code, currency, timezone)
  values (
    p_shop_id,
    trim(p_branch_name),
    nullif(trim(coalesce(p_branch_code, '')), ''),
    v_cur,
    coalesce(nullif(trim(p_timezone), ''), 'Africa/Cairo')
  )
  returning * into v_branch;

  return jsonb_build_object(
    'shop_id', p_shop_id,
    'branch_id', v_branch.id,
    'branch_name', v_branch.name,
    'currency', v_branch.currency,
    'ingest_key', v_branch.ingest_key
  );
end;
$$;

-- ============================================================================
-- 6) الفهارس
-- ============================================================================

create index if not exists branches_shop_idx
  on public.branches (shop_id);

create index if not exists summaries_shop_date_idx
  on public.hourly_summaries (shop_id, business_date desc);

create index if not exists summaries_branch_date_idx
  on public.hourly_summaries (branch_id, business_date desc);

create index if not exists summaries_bucket_idx
  on public.hourly_summaries (bucket_hour desc);

create index if not exists summaries_shop_bucket_idx
  on public.hourly_summaries (shop_id, bucket_hour desc);

create index if not exists staff_shop_idx
  on public.staff (shop_id);

create index if not exists staff_branch_idx
  on public.staff (branch_id);

create index if not exists attendance_branch_date_idx
  on public.attendance (branch_id, work_date desc);

create index if not exists attendance_staff_date_idx
  on public.attendance (staff_id, work_date desc);

-- ============================================================================
-- 7) الصلاحيات
--    anon: مفيش أي وصول للجداول، بس تنفيذ دالة الرفع.
--    authenticated: قراءة بس (وRLS بتحدد صفوفه).
-- ============================================================================

revoke all on public.shops            from anon;
revoke all on public.branches         from anon;
revoke all on public.hourly_summaries from anon;
revoke all on public.staff            from anon;
revoke all on public.attendance       from anon;

revoke insert, update, delete, truncate, references, trigger
  on public.shops, public.branches, public.hourly_summaries,
     public.staff, public.attendance
  from authenticated;

grant select on public.shops, public.branches, public.hourly_summaries,
                public.staff, public.attendance
  to authenticated;

revoke all on function public.current_owner_shop_ids() from public;
revoke all on function public.current_owner_shop_ids() from anon;
grant execute on function public.current_owner_shop_ids() to authenticated;

revoke all on function public.ingest_hourly_summary(uuid, text, timestamptz, jsonb) from public;
grant execute on function public.ingest_hourly_summary(uuid, text, timestamptz, jsonb) to anon, authenticated;

revoke all on function public.ingest_attendance(uuid, text, date, jsonb, jsonb) from public;
grant execute on function public.ingest_attendance(uuid, text, date, jsonb, jsonb) to anon, authenticated;

revoke all on function public.create_shop_with_branch(text, text, text, text, text) from public;
revoke all on function public.create_shop_with_branch(text, text, text, text, text) from anon;
grant execute on function public.create_shop_with_branch(text, text, text, text, text) to authenticated;

revoke all on function public.add_branch(uuid, text, text, text, text) from public;
revoke all on function public.add_branch(uuid, text, text, text, text) from anon;
grant execute on function public.add_branch(uuid, text, text, text, text) to authenticated;

-- ============================================================================
-- 8) تحقق سريع (بيطبع نتيجة، مش بيغيّر حاجة)
-- ============================================================================

do $$
declare
  v_tables integer;
begin
  select count(*) into v_tables
  from information_schema.tables
  where table_schema = 'public'
    and table_name in ('shops', 'branches', 'hourly_summaries', 'staff', 'attendance');

  raise notice 'الجداول: % من 5', v_tables;
  raise notice 'الدوال: ingest_hourly_summary / ingest_attendance / create_shop_with_branch / add_branch';
end;
$$;

-- ============================================================================
-- 9) بعد التنفيذ: إنشاء المتجر وأول فرع
--
-- من التطبيق (والمستخدم مسجل دخول كمالك):
--   select public.create_shop_with_branch('اسم المطعم', 'فرع كفر الشيخ', 'KFS', 'EGP', 'Africa/Cairo');
--
-- من الـ SQL Editor (تشغيل إداري بدون تسجيل دخول): فك التعليق وحدد إيميل المالك
-- بعد ما يكون عمل حساب في auth.users، وشغّل البلوك ده مرة واحدة.
--
-- do $$
-- declare
--   v_owner  uuid;
--   v_shop   uuid;
--   v_branch uuid;
--   v_key    text;
-- begin
--   select id into v_owner from auth.users where email = 'OWNER_EMAIL_HERE';
--   if v_owner is null then
--     raise exception 'مفيش مستخدم بالإيميل ده في auth.users';
--   end if;
--
--   insert into public.shops (name, owner_id)
--   values ('اسم المطعم', v_owner)
--   on conflict (owner_id) do update set name = excluded.name
--   returning id into v_shop;
--
--   insert into public.branches (shop_id, name, code, currency, timezone)
--   values (v_shop, 'فرع كفر الشيخ', 'KFS', 'EGP', 'Africa/Cairo')
--   returning id, ingest_key into v_branch, v_key;
--
--   raise notice 'shop_id=%', v_shop;
--   raise notice 'branch_id=%', v_branch;
--   raise notice 'ingest_key=%', v_key;
-- end $$;
-- ============================================================================

-- ============================================================================
-- إضافات: المزامنة (sync) — نفس محتوى egsoft-dashboard-sync.sql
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
-- حارس: نسخة واحدة بس من public.request_branch_sync بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'request_branch_sync'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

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
-- حارس: نسخة واحدة بس من public.claim_sync_request بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'claim_sync_request'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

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
-- حارس: نسخة واحدة بس من public.ingest_hourly_summary بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','timestamp with time zone','jsonb'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'ingest_hourly_summary'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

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

-- ============================================================================
-- إضافات: تعدد المتاجر (shop code) — نفس محتوى egsoft-dashboard-multitenant.sql
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1) أعمدة الكود والإيميل
-- ----------------------------------------------------------------------------
alter table public.shops add column if not exists code text;
alter table public.shops add column if not exists owner_email text;

alter table public.shops
  alter column code set default upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10));

update public.shops
   set code = upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10))
 where code is null;

alter table public.shops alter column code set not null;
alter table public.shops alter column owner_id drop not null;

create unique index if not exists shops_code_unique on public.shops (upper(code));

-- ----------------------------------------------------------------------------
-- 2) المالك بيربط حسابه بكود المتجر
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.claim_shop_by_code بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'claim_shop_by_code'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.claim_shop_by_code(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_email  text;
  v_shop   public.shops;
  v_other  uuid;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;
  if coalesce(trim(p_code), '') = '' then
    raise exception 'اكتب كود المتجر';
  end if;

  select u.email into v_email from auth.users u where u.id = v_uid;

  select * into v_shop
  from public.shops s
  where upper(s.code) = upper(trim(p_code))
  for update;

  if not found then
    raise exception 'كود المتجر غلط' using errcode = '22023';
  end if;

  if v_shop.owner_id is not null and v_shop.owner_id <> v_uid then
    raise exception 'المتجر ده مربوط بحساب تاني' using errcode = '42501';
  end if;

  select s.id into v_other
  from public.shops s
  where s.owner_id = v_uid
    and s.id <> v_shop.id
  limit 1;

  if v_other is not null then
    raise exception 'الحساب ده مربوط بمتجر تاني بالفعل' using errcode = '23505';
  end if;

  update public.shops
     set owner_id = v_uid,
         owner_email = v_email
   where id = v_shop.id
   returning * into v_shop;

  return jsonb_build_object(
    'ok', true,
    'shop_id', v_shop.id,
    'shop_name', v_shop.name,
    'shop_code', v_shop.code,
    'branches', (
      select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'currency', b.currency)), '[]'::jsonb)
      from public.branches b
      where b.shop_id = v_shop.id
    )
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 3) تطبيق الفرع بيسجل فرعه بكود المتجر وياخد مفتاح الرفع
--    الكود هو السر هنا: اللي معاه الكود يقدر يضيف فرع للمتجر.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.register_branch بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text','text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'register_branch'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.register_branch(
  p_shop_code   text,
  p_branch_name text,
  p_branch_code text default null,
  p_currency    text default 'EGP',
  p_timezone    text default 'Africa/Cairo'
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_shop   public.shops;
  v_cur    text := upper(coalesce(nullif(trim(p_currency), ''), 'EGP'));
  v_branch public.branches;
begin
  if coalesce(trim(p_shop_code), '') = '' then
    raise exception 'كود المتجر مطلوب';
  end if;
  if coalesce(trim(p_branch_name), '') = '' then
    raise exception 'اسم الفرع مطلوب';
  end if;
  if v_cur not in ('EGP', 'SAR') then
    raise exception 'العملة لازم تكون EGP أو SAR';
  end if;

  select * into v_shop from public.shops s where upper(s.code) = upper(trim(p_shop_code));
  if not found then
    raise exception 'كود المتجر غلط' using errcode = '22023';
  end if;

  -- نفس الفرع بنفس الاسم؟ رجّع نفسه بدل ما نكرره
  select * into v_branch
  from public.branches b
  where b.shop_id = v_shop.id
    and b.name = trim(p_branch_name)
  limit 1;

  if found then
    return jsonb_build_object(
      'ok', true,
      'shop_id', v_shop.id,
      'shop_code', v_shop.code,
      'branch_id', v_branch.id,
      'branch_name', v_branch.name,
      'currency', v_branch.currency,
      'ingest_key', v_branch.ingest_key,
      'existing', true
    );
  end if;

  insert into public.branches (shop_id, name, code, currency, timezone)
  values (
    v_shop.id,
    trim(p_branch_name),
    nullif(trim(coalesce(p_branch_code, '')), ''),
    v_cur,
    coalesce(nullif(trim(p_timezone), ''), 'Africa/Cairo')
  )
  returning * into v_branch;

  return jsonb_build_object(
    'ok', true,
    'shop_id', v_shop.id,
    'shop_code', v_shop.code,
    'branch_id', v_branch.id,
    'branch_name', v_branch.name,
    'currency', v_branch.currency,
    'ingest_key', v_branch.ingest_key,
    'existing', false
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 4) إنشاء متجر جديد بكود (للي بيبيع/بينصّب البرنامج)
--    المتجر بيتعمل من غير مالك، والمالك بيربطه بعدين بالكود.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.create_shop_code بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'create_shop_code'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.create_shop_code(p_shop_name text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid  uuid := auth.uid();
  v_shop public.shops;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;
  if coalesce(trim(p_shop_name), '') = '' then
    raise exception 'اسم المتجر مطلوب';
  end if;

  insert into public.shops (name, owner_id, code)
  values (trim(p_shop_name), null, default)
  returning * into v_shop;

  return jsonb_build_object(
    'ok', true,
    'shop_id', v_shop.id,
    'shop_name', v_shop.name,
    'shop_code', v_shop.code
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 5) create_shop_with_branch بترجع الكود كمان
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.create_shop_with_branch بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text','text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'create_shop_with_branch'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.create_shop_with_branch(
  p_shop_name   text,
  p_branch_name text,
  p_branch_code text default null,
  p_currency    text default 'EGP',
  p_timezone    text default 'Africa/Cairo'
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := auth.uid();
  v_shop    public.shops;
  v_branch  public.branches;
  v_cur     text := upper(coalesce(nullif(trim(p_currency), ''), 'EGP'));
  v_email   text;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;
  if coalesce(trim(p_shop_name), '') = '' or coalesce(trim(p_branch_name), '') = '' then
    raise exception 'اسم المتجر واسم الفرع مطلوبين';
  end if;
  if v_cur not in ('EGP', 'SAR') then
    raise exception 'العملة لازم تكون EGP أو SAR';
  end if;

  select u.email into v_email from auth.users u where u.id = v_uid;

  select * into v_shop from public.shops s where s.owner_id = v_uid;
  if not found then
    insert into public.shops (name, owner_id, owner_email)
    values (trim(p_shop_name), v_uid, v_email)
    returning * into v_shop;
  end if;

  select * into v_branch
  from public.branches b
  where b.shop_id = v_shop.id
  order by b.created_at
  limit 1;

  if not found then
    insert into public.branches (shop_id, name, code, currency, timezone)
    values (
      v_shop.id,
      trim(p_branch_name),
      nullif(trim(coalesce(p_branch_code, '')), ''),
      v_cur,
      coalesce(nullif(trim(p_timezone), ''), 'Africa/Cairo')
    )
    returning * into v_branch;
  end if;

  return jsonb_build_object(
    'shop_id', v_shop.id,
    'shop_name', v_shop.name,
    'shop_code', v_shop.code,
    'branch_id', v_branch.id,
    'branch_name', v_branch.name,
    'currency', v_branch.currency,
    'ingest_key', v_branch.ingest_key
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 6) الصلاحيات
-- ----------------------------------------------------------------------------
revoke all on function public.claim_shop_by_code(text) from public;
revoke all on function public.claim_shop_by_code(text) from anon;
grant execute on function public.claim_shop_by_code(text) to authenticated;

revoke all on function public.register_branch(text, text, text, text, text) from public;
grant execute on function public.register_branch(text, text, text, text, text) to anon, authenticated;

revoke all on function public.create_shop_code(text) from public;
revoke all on function public.create_shop_code(text) from anon;
grant execute on function public.create_shop_code(text) to authenticated;

revoke all on function public.create_shop_with_branch(text, text, text, text, text) from public;
revoke all on function public.create_shop_with_branch(text, text, text, text, text) from anon;
grant execute on function public.create_shop_with_branch(text, text, text, text, text) to authenticated;

-- ----------------------------------------------------------------------------
-- 7) تحقق
-- ----------------------------------------------------------------------------
do $$
declare
  v_code_col integer;
  v_nullable integer;
begin
  select count(*) into v_code_col
  from information_schema.columns
  where table_schema = 'public' and table_name = 'shops' and column_name = 'code';

  select count(*) into v_nullable
  from information_schema.columns
  where table_schema = 'public' and table_name = 'shops'
    and column_name = 'owner_id' and is_nullable = 'YES';

  raise notice 'shops.code: %', case when v_code_col = 1 then 'موجود' else 'ناقص' end;
  raise notice 'owner_id nullable: %', case when v_nullable = 1 then 'أيوه' else 'لأ' end;
end;
$$;



-- ============================================================================
-- [2/36] egsoft-dashboard-multitenant.sql
-- المتاجر المتعددة وأكوادها
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — تعدد المتاجر (shop code)
-- ملف تكميلي آمن لو اتنفّذ أكتر من مرة.
--
-- الفكرة: كل متجر ليه كود واحد بيتسلّم لصاحبه. المالك بيعمل حساب على الموقع
-- ويدخل الكود، فالمتجر يتزرع على حسابه، ويشوف فروعه هو بس.
--
-- اللي بيضيفه:
--   1) shops.code (كود المتجر) + shops.owner_email
--   2) owner_id بيقبل يكون فاضي (متجر متعملش عليه مطالبة لسه)
--   3) claim_shop_by_code: المالك بيربط حسابه بكود المتجر
--   4) register_branch: تطبيق الفرع بيسجل فرعه بكود المتجر وياخد مفتاح الرفع
--   5) create_shop_code: إنشاء متجر جديد بكود (للي بيبيع/بينصّب البرنامج)
--   6) create_shop_with_branch: بقت بترجع الكود كمان
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1) أعمدة الكود والإيميل
-- ----------------------------------------------------------------------------
alter table public.shops add column if not exists code text;
alter table public.shops add column if not exists owner_email text;

alter table public.shops
  alter column code set default upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10));

update public.shops
   set code = upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10))
 where code is null;

alter table public.shops alter column code set not null;
alter table public.shops alter column owner_id drop not null;

create unique index if not exists shops_code_unique on public.shops (upper(code));

-- ----------------------------------------------------------------------------
-- 2) المالك بيربط حسابه بكود المتجر
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.claim_shop_by_code بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'claim_shop_by_code'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.claim_shop_by_code(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_email  text;
  v_shop   public.shops;
  v_other  uuid;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;
  if coalesce(trim(p_code), '') = '' then
    raise exception 'اكتب كود المتجر';
  end if;

  select u.email into v_email from auth.users u where u.id = v_uid;

  select * into v_shop
  from public.shops s
  where upper(s.code) = upper(trim(p_code))
  for update;

  if not found then
    raise exception 'كود المتجر غلط' using errcode = '22023';
  end if;

  if v_shop.owner_id is not null and v_shop.owner_id <> v_uid then
    raise exception 'المتجر ده مربوط بحساب تاني' using errcode = '42501';
  end if;

  select s.id into v_other
  from public.shops s
  where s.owner_id = v_uid
    and s.id <> v_shop.id
  limit 1;

  if v_other is not null then
    raise exception 'الحساب ده مربوط بمتجر تاني بالفعل' using errcode = '23505';
  end if;

  update public.shops
     set owner_id = v_uid,
         owner_email = v_email
   where id = v_shop.id
   returning * into v_shop;

  return jsonb_build_object(
    'ok', true,
    'shop_id', v_shop.id,
    'shop_name', v_shop.name,
    'shop_code', v_shop.code,
    'branches', (
      select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'currency', b.currency)), '[]'::jsonb)
      from public.branches b
      where b.shop_id = v_shop.id
    )
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 3) تطبيق الفرع بيسجل فرعه بكود المتجر وياخد مفتاح الرفع
--    الكود هو السر هنا: اللي معاه الكود يقدر يضيف فرع للمتجر.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.register_branch بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text','text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'register_branch'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.register_branch(
  p_shop_code   text,
  p_branch_name text,
  p_branch_code text default null,
  p_currency    text default 'EGP',
  p_timezone    text default 'Africa/Cairo'
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_shop   public.shops;
  v_cur    text := upper(coalesce(nullif(trim(p_currency), ''), 'EGP'));
  v_branch public.branches;
begin
  if coalesce(trim(p_shop_code), '') = '' then
    raise exception 'كود المتجر مطلوب';
  end if;
  if coalesce(trim(p_branch_name), '') = '' then
    raise exception 'اسم الفرع مطلوب';
  end if;
  if v_cur not in ('EGP', 'SAR') then
    raise exception 'العملة لازم تكون EGP أو SAR';
  end if;

  select * into v_shop from public.shops s where upper(s.code) = upper(trim(p_shop_code));
  if not found then
    raise exception 'كود المتجر غلط' using errcode = '22023';
  end if;

  -- نفس الفرع بنفس الاسم؟ رجّع نفسه بدل ما نكرره
  select * into v_branch
  from public.branches b
  where b.shop_id = v_shop.id
    and b.name = trim(p_branch_name)
  limit 1;

  if found then
    return jsonb_build_object(
      'ok', true,
      'shop_id', v_shop.id,
      'shop_code', v_shop.code,
      'branch_id', v_branch.id,
      'branch_name', v_branch.name,
      'currency', v_branch.currency,
      'ingest_key', v_branch.ingest_key,
      'existing', true
    );
  end if;

  insert into public.branches (shop_id, name, code, currency, timezone)
  values (
    v_shop.id,
    trim(p_branch_name),
    nullif(trim(coalesce(p_branch_code, '')), ''),
    v_cur,
    coalesce(nullif(trim(p_timezone), ''), 'Africa/Cairo')
  )
  returning * into v_branch;

  return jsonb_build_object(
    'ok', true,
    'shop_id', v_shop.id,
    'shop_code', v_shop.code,
    'branch_id', v_branch.id,
    'branch_name', v_branch.name,
    'currency', v_branch.currency,
    'ingest_key', v_branch.ingest_key,
    'existing', false
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 4) إنشاء متجر جديد بكود (للي بيبيع/بينصّب البرنامج)
--    المتجر بيتعمل من غير مالك، والمالك بيربطه بعدين بالكود.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.create_shop_code بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'create_shop_code'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.create_shop_code(p_shop_name text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid  uuid := auth.uid();
  v_shop public.shops;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;
  if coalesce(trim(p_shop_name), '') = '' then
    raise exception 'اسم المتجر مطلوب';
  end if;

  insert into public.shops (name, owner_id, code)
  values (trim(p_shop_name), null, default)
  returning * into v_shop;

  return jsonb_build_object(
    'ok', true,
    'shop_id', v_shop.id,
    'shop_name', v_shop.name,
    'shop_code', v_shop.code
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 5) create_shop_with_branch بترجع الكود كمان
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.create_shop_with_branch بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text','text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'create_shop_with_branch'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.create_shop_with_branch(
  p_shop_name   text,
  p_branch_name text,
  p_branch_code text default null,
  p_currency    text default 'EGP',
  p_timezone    text default 'Africa/Cairo'
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := auth.uid();
  v_shop    public.shops;
  v_branch  public.branches;
  v_cur     text := upper(coalesce(nullif(trim(p_currency), ''), 'EGP'));
  v_email   text;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;
  if coalesce(trim(p_shop_name), '') = '' or coalesce(trim(p_branch_name), '') = '' then
    raise exception 'اسم المتجر واسم الفرع مطلوبين';
  end if;
  if v_cur not in ('EGP', 'SAR') then
    raise exception 'العملة لازم تكون EGP أو SAR';
  end if;

  select u.email into v_email from auth.users u where u.id = v_uid;

  select * into v_shop from public.shops s where s.owner_id = v_uid;
  if not found then
    insert into public.shops (name, owner_id, owner_email)
    values (trim(p_shop_name), v_uid, v_email)
    returning * into v_shop;
  end if;

  select * into v_branch
  from public.branches b
  where b.shop_id = v_shop.id
  order by b.created_at
  limit 1;

  if not found then
    insert into public.branches (shop_id, name, code, currency, timezone)
    values (
      v_shop.id,
      trim(p_branch_name),
      nullif(trim(coalesce(p_branch_code, '')), ''),
      v_cur,
      coalesce(nullif(trim(p_timezone), ''), 'Africa/Cairo')
    )
    returning * into v_branch;
  end if;

  return jsonb_build_object(
    'shop_id', v_shop.id,
    'shop_name', v_shop.name,
    'shop_code', v_shop.code,
    'branch_id', v_branch.id,
    'branch_name', v_branch.name,
    'currency', v_branch.currency,
    'ingest_key', v_branch.ingest_key
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 6) الصلاحيات
-- ----------------------------------------------------------------------------
revoke all on function public.claim_shop_by_code(text) from public;
revoke all on function public.claim_shop_by_code(text) from anon;
grant execute on function public.claim_shop_by_code(text) to authenticated;

revoke all on function public.register_branch(text, text, text, text, text) from public;
grant execute on function public.register_branch(text, text, text, text, text) to anon, authenticated;

revoke all on function public.create_shop_code(text) from public;
revoke all on function public.create_shop_code(text) from anon;
grant execute on function public.create_shop_code(text) to authenticated;

revoke all on function public.create_shop_with_branch(text, text, text, text, text) from public;
revoke all on function public.create_shop_with_branch(text, text, text, text, text) from anon;
grant execute on function public.create_shop_with_branch(text, text, text, text, text) to authenticated;

-- ----------------------------------------------------------------------------
-- 7) تحقق
-- ----------------------------------------------------------------------------
do $$
declare
  v_code_col integer;
  v_nullable integer;
begin
  select count(*) into v_code_col
  from information_schema.columns
  where table_schema = 'public' and table_name = 'shops' and column_name = 'code';

  select count(*) into v_nullable
  from information_schema.columns
  where table_schema = 'public' and table_name = 'shops'
    and column_name = 'owner_id' and is_nullable = 'YES';

  raise notice 'shops.code: %', case when v_code_col = 1 then 'موجود' else 'ناقص' end;
  raise notice 'owner_id nullable: %', case when v_nullable = 1 then 'أيوه' else 'لأ' end;
end;
$$;



-- ============================================================================
-- [3/36] egsoft-dashboard-branch-login.sql
-- كلمة سر الفرع، وعمود branches.login_password_hash
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — دخول الفرع بكود وكلمة سر
-- ملف تكميلي آمن لو اتنفّذ أكتر من مرة.
--
-- الفكرة:
--   - كل فرع ليه كلمة سر بيحددها من تطبيق الفرع (بمفتاح الرفع، من غير القديمة).
--   - الموقع بياخد كود الفرع + كلمة السر، ويرجّع توكن قصير العمر مربوط بالفرع ده.
--   - كل قراءة بعد كده بتمر بدالة واحدة بتقرا بالتوكن، فالتوكن ما يفتحش غير الفرع بتاعه.
--
-- اللي بيضيفه:
--   1) أعمدة كلمة السر وحماية المحاولات على branches
--   2) جدول branch_sessions (التوكن متخزن مشفّر)
--   3) set_branch_password / branch_login / branch_session_data / branch_logout
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1) أعمدة الفرع
-- ----------------------------------------------------------------------------
alter table public.branches add column if not exists login_password_hash text;
alter table public.branches add column if not exists login_password_updated_at timestamptz;
alter table public.branches add column if not exists login_failed_count integer not null default 0;
alter table public.branches add column if not exists login_locked_until timestamptz;

-- كود الفرع بيتولد تلقائي لو مش موجود، ولازم يكون فريد على مستوى المشروع
alter table public.branches
  alter column code set default upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 6));

update public.branches
   set code = upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 6))
 where code is null;

create unique index if not exists branches_code_global_unique
  on public.branches (upper(code))
  where code is not null;

-- ----------------------------------------------------------------------------
-- 2) جدول الجلسات
--    التوكن نفسه ما بيتخزنش، بنخزن بصمته (sha256).
-- ----------------------------------------------------------------------------
create table if not exists public.branch_sessions (
  id            uuid primary key default gen_random_uuid(),
  branch_id     uuid not null references public.branches (id) on delete cascade,
  shop_id       uuid not null references public.shops (id) on delete cascade,
  token_hash    text not null unique,
  created_at    timestamptz not null default now(),
  expires_at    timestamptz not null,
  last_used_at  timestamptz,
  revoked_at    timestamptz
);

create index if not exists branch_sessions_branch_idx
  on public.branch_sessions (branch_id, created_at desc);

alter table public.branch_sessions enable row level security;
-- مفيش أي policy: الجلسات بتتقرا وتتكتب من الدوال بس.

-- ----------------------------------------------------------------------------
-- 3) تحديد كلمة سر الفرع (من تطبيق الفرع، بمفتاح الرفع)
--    مش محتاج القديمة: مفتاح الرفع هو السلطة.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.set_branch_password بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'set_branch_password'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.set_branch_password(
  p_branch_id   uuid,
  p_ingest_key  text,
  p_password    text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch public.branches;
begin
  if length(coalesce(p_password, '')) < 8 then
    raise exception 'كلمة السر لازم 8 حروف أو أكتر' using errcode = '22023';
  end if;

  select * into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  update public.branches
     set login_password_hash = extensions.crypt(p_password, extensions.gen_salt('bf')),
         login_password_updated_at = now(),
         login_failed_count = 0,
         login_locked_until = null
   where id = v_branch.id;

  -- تغيير كلمة السر بيقفل أي جلسة مفتوحة للفرع
  update public.branch_sessions
     set revoked_at = now()
   where branch_id = v_branch.id
     and revoked_at is null;

  return jsonb_build_object(
    'ok', true,
    'branch_id', v_branch.id,
    'branch_code', v_branch.code,
    'updated_at', now()
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 4) دخول الفرع: كود + كلمة سر → توكن
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.branch_login بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'branch_login'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.branch_login(
  p_code     text,
  p_password text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch   public.branches;
  v_shop     public.shops;
  v_token    text;
  v_expires  timestamptz := now() + interval '12 hours';
  v_id       uuid;
  v_generic  text := 'كود الفرع أو كلمة السر غلط';
begin
  if coalesce(trim(p_code), '') = '' or coalesce(p_password, '') = '' then
    raise exception 'كود الفرع وكلمة السر مطلوبين' using errcode = '22023';
  end if;

  select * into v_branch
  from public.branches b
  where upper(coalesce(b.code, '')) = upper(trim(p_code))
  limit 1;

  -- الفشل بيرجع ok=false مش exception، عشان عدّاد المحاولات يتسجل فعلًا
  -- (لو رمينا exception بيتلغي التحديث كله مع المعاملة)
  if not found or v_branch.login_password_hash is null then
    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  if v_branch.login_locked_until is not null and v_branch.login_locked_until > now() then
    return jsonb_build_object(
      'ok', false,
      'error', 'محاولات كتير غلط. جرّب تاني بعد ربع ساعة.',
      'locked_until', v_branch.login_locked_until
    );
  end if;

  if extensions.crypt(p_password, v_branch.login_password_hash) <> v_branch.login_password_hash then
    update public.branches
       set login_failed_count = case
             when login_failed_count + 1 >= 5 then 0
             else login_failed_count + 1
           end,
           login_locked_until = case
             when login_failed_count + 1 >= 5 then now() + interval '15 minutes'
             else login_locked_until
           end
     where id = v_branch.id;

    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  select * into v_shop from public.shops s where s.id = v_branch.shop_id;

  update public.branches
     set login_failed_count = 0,
         login_locked_until = null
   where id = v_branch.id;

  v_token := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');

  insert into public.branch_sessions (branch_id, shop_id, token_hash, expires_at)
  values (
    v_branch.id,
    v_branch.shop_id,
    encode(extensions.digest(v_token, 'sha256'), 'hex'),
    v_expires
  )
  returning id into v_id;

  delete from public.branch_sessions
  where branch_id = v_branch.id
    and expires_at < now() - interval '7 days';

  return jsonb_build_object(
    'ok', true,
    'token', v_token,
    'expires_at', v_expires,
    'branch', jsonb_build_object(
      'id', v_branch.id,
      'name', v_branch.name,
      'code', v_branch.code,
      'currency', v_branch.currency,
      'timezone', v_branch.timezone
    ),
    'shop', jsonb_build_object('name', v_shop.name, 'code', v_shop.code)
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 5) كل اللي الموقع محتاجه لفرع واحد، بالتوكن
--    p_date ممكن تبقى null → أحدث يوم فيه بيانات
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.branch_session_data بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','date'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'branch_session_data'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.branch_session_data(
  p_token text,
  p_date  date default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session  public.branch_sessions;
  v_branch   public.branches;
  v_shop     public.shops;
  v_date     date;
  v_open     boolean;
begin
  if coalesce(p_token, '') = '' then
    raise exception 'التوكن مطلوب' using errcode = '28000';
  end if;

  select * into v_session
  from public.branch_sessions s
  where s.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
    and s.revoked_at is null
    and s.expires_at > now();

  if not found then
    raise exception 'الجلسة انتهت، سجّل دخول تاني' using errcode = '28000';
  end if;

  select * into v_branch from public.branches b where b.id = v_session.branch_id;
  select * into v_shop from public.shops s where s.id = v_branch.shop_id;

  update public.branch_sessions set last_used_at = now() where id = v_session.id;

  v_date := coalesce(
    p_date,
    (select max(business_date) from public.hourly_summaries where branch_id = v_branch.id)
  );

  -- الفرع شغال دلوقتي؟ (من مواعيد الفتح والقفل بتوقيت الفرع)
  v_open := (
    case
      when v_branch.closes_at > v_branch.opens_at then
        (now() at time zone v_branch.timezone)::time between v_branch.opens_at and v_branch.closes_at
      else
        (now() at time zone v_branch.timezone)::time >= v_branch.opens_at
        or (now() at time zone v_branch.timezone)::time < v_branch.closes_at
    end
  );

  return jsonb_build_object(
    'session', jsonb_build_object('expires_at', v_session.expires_at),
    'branch', jsonb_build_object(
      'id', v_branch.id,
      'name', v_branch.name,
      'code', v_branch.code,
      'currency', v_branch.currency,
      'timezone', v_branch.timezone,
      'opens_at', v_branch.opens_at,
      'closes_at', v_branch.closes_at,
      'is_open', v_open,
      'last_seen_at', v_branch.last_seen_at
    ),
    'shop', jsonb_build_object('name', v_shop.name, 'code', v_shop.code),
    'date', v_date,
    'days', (
      select coalesce(jsonb_agg(d.business_date order by d.business_date desc), '[]'::jsonb)
      from (
        select distinct business_date
        from public.hourly_summaries
        where branch_id = v_branch.id
        order by business_date desc
        limit 60
      ) d
    ),
    'day', (
      select jsonb_build_object(
        'sales', coalesce(sum(sales_total), 0),
        'orders', coalesce(sum(orders_count), 0),
        'cancelled_orders', coalesce(sum(cancelled_orders), 0),
        'cancelled_amount', coalesce(sum(cancelled_amount), 0),
        'cash', coalesce(sum(cash_total), 0),
        'card', coalesce(sum(card_total), 0),
        'wallet', coalesce(sum(wallet_total), 0),
        'expenses_total', coalesce(sum(expenses_total), 0),
        'returns_count', coalesce(sum(returns_count), 0),
        'returns_amount', coalesce(sum(returns_amount), 0),
        'open_tables', coalesce((array_agg(open_tables order by bucket_hour desc))[1], 0),
        'running_delivery', coalesce((array_agg(running_delivery order by bucket_hour desc))[1], 0),
        'items', (
          select coalesce(jsonb_agg(x order by x->>'quantity' desc), '[]'::jsonb)
          from (
            select jsonb_build_object(
                     'name', coalesce(i->>'name', 'صنف'),
                     'category', coalesce(i->>'category', ''),
                     'quantity', sum(coalesce((i->>'quantity')::numeric, 0)),
                     'revenue', sum(coalesce((i->>'revenue')::numeric, 0))
                   ) as x
            from public.hourly_summaries h, jsonb_array_elements(h.top_items) i
            where h.branch_id = v_branch.id and h.business_date = v_date
            group by coalesce(i->>'name', 'صنف'), coalesce(i->>'category', '')
          ) t
        ),
        'expenses', (
          select coalesce(jsonb_agg(x order by x->>'amount' desc), '[]'::jsonb)
          from (
            select jsonb_build_object(
                     'category', coalesce(e->>'category', 'مصروف'),
                     'amount', sum(coalesce((e->>'amount')::numeric, 0))
                   ) as x
            from public.hourly_summaries h, jsonb_array_elements(h.expenses) e
            where h.branch_id = v_branch.id and h.business_date = v_date
            group by coalesce(e->>'category', 'مصروف')
          ) t
        ),
        'returns', (
          select coalesce(jsonb_agg(x order by x->>'at' desc), '[]'::jsonb)
          from (
            select jsonb_build_object(
                     'kind', coalesce(r->>'kind', 'cancel'),
                     'reference', coalesce(r->>'reference', '—'),
                     'amount', coalesce((r->>'amount')::numeric, 0),
                     'reason', coalesce(r->>'reason', ''),
                     'by', coalesce(r->>'by', ''),
                     'at', coalesce(r->>'at', h.bucket_hour::text)
                   ) as x
            from public.hourly_summaries h, jsonb_array_elements(h.returns_items) r
            where h.branch_id = v_branch.id and h.business_date = v_date
          ) t
        )
      )
      from public.hourly_summaries
      where branch_id = v_branch.id and business_date = v_date
    ),
    'previous_sales', (
      select coalesce(sum(sales_total), 0)
      from public.hourly_summaries
      where branch_id = v_branch.id and business_date = v_date - 1
    ),
    'trend', (
      select coalesce(jsonb_agg(jsonb_build_object('date', business_date, 'sales', total) order by business_date), '[]'::jsonb)
      from (
        select business_date, sum(sales_total) as total
        from public.hourly_summaries
        where branch_id = v_branch.id
          and business_date between v_date - 6 and v_date
        group by business_date
      ) t
    ),
    'staff', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', st.id,
               'name', st.name,
               'role', coalesce(st.role, ''),
               'checked_in', a.check_in_at is not null,
               'check_in_at', a.check_in_at,
               'late_minutes', coalesce(a.late_minutes, 0)
             ) order by st.name), '[]'::jsonb)
      from public.staff st
      left join public.attendance a
        on a.staff_id = st.id
       and a.work_date = (now() at time zone v_branch.timezone)::date
      where st.branch_id = v_branch.id
        and st.is_active
    )
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 6) خروج
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.branch_logout بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'branch_logout'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.branch_logout(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.branch_sessions
     set revoked_at = now()
   where token_hash = encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex')
     and revoked_at is null;
  return jsonb_build_object('ok', true);
end;
$$;

-- ----------------------------------------------------------------------------
-- 7) الصلاحيات
-- ----------------------------------------------------------------------------
revoke all on public.branch_sessions from anon, authenticated;

revoke all on function public.set_branch_password(uuid, text, text) from public;
grant execute on function public.set_branch_password(uuid, text, text) to anon, authenticated;

revoke all on function public.branch_login(text, text) from public;
grant execute on function public.branch_login(text, text) to anon, authenticated;

revoke all on function public.branch_session_data(text, date) from public;
grant execute on function public.branch_session_data(text, date) to anon, authenticated;

revoke all on function public.branch_logout(text) from public;
grant execute on function public.branch_logout(text) to anon, authenticated;

-- ----------------------------------------------------------------------------
-- 8) تحقق
-- ----------------------------------------------------------------------------
do $$
declare
  v_cols integer;
  v_tbl integer;
begin
  select count(*) into v_cols
  from information_schema.columns
  where table_schema = 'public' and table_name = 'branches'
    and column_name in ('login_password_hash', 'login_failed_count', 'login_locked_until');

  select count(*) into v_tbl
  from information_schema.tables
  where table_schema = 'public' and table_name = 'branch_sessions';

  raise notice 'أعمدة كلمة السر: % من 3', v_cols;
  raise notice 'branch_sessions: %', case when v_tbl = 1 then 'جاهز' else 'ناقص' end;
end;
$$;



-- ============================================================================
-- [4/36] egsoft-dashboard-owner-login.sql
-- حساب المالك وجلساته
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — دخول المالك باسم المستخدم
-- ملف تكميلي آمن لو اتنفّذ أكتر من مرة.
--
-- الفكرة:
--   - تطبيق الفرع بيكتب في إعدادات الجهاز اسم مستخدم المالك وكلمة السر (شاشة
--     «حساب المالك على الموقع»)، وبيبعتهما مع تسجيل الفرع ومع كل رفع ساعة،
--     وكلمة السر بتوصل عن طريق set_branch_password بمفتاح الفرع.
--   - الموقع بيحوّلهم لحساب مالك واحد لكل اسم مستخدم: اسم المستخدم + كلمة السر
--     بيفتحوا كل الفروع اللي مسجلة بنفس الاسم، في متجر واحد أو أكتر.
--   - كود الفرع + كلمة السر فضل شغال زي ما هو للفرع اللي صاحبه ما كتبش اسم
--     مستخدم، وبيفتح الفرع ده لوحده.
--
-- اللي بيضيفه:
--   1) أعمدة owner_username / owner_new_account على branches (لو مش موجودة)
--   2) جدول owner_accounts (اسم المستخدم + بصمة كلمة السر + حماية المحاولات)
--   3) تريجر بيحدّث حساب المالك من الفرع، من غير ما يلمس set_branch_password
--   4) جدول dashboard_sessions (توكن الموقع، متخزن مشفّر)
--   5) dashboard_login_owner / dashboard_login_branch / dashboard_session_info
--      / dashboard_logout
--   6) دوال القراءة اللي الموقع بيقرا بيها: الفروع، الأيام، اليوم، الترند،
--      التشغيل، طلب الرفع
--   7) الصلاحيات
--
-- ملاحظة: الدوال القديمة branch_login / branch_session_data / set_branch_password
-- ما بتتغيّرش هنا. الحساب بيتزامن مع الفرع من التريجر، فاللي بيحدد كلمة السر
-- فضل زي ما هو.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1) أعمدة الفرع
--    (لو المشروع بيستخدم النسخة اللي فيها العمودين بالفعل، السطور دي مش بتعمل حاجة)
-- ----------------------------------------------------------------------------
alter table public.branches add column if not exists owner_username text;
alter table public.branches add column if not exists owner_new_account boolean not null default false;

create index if not exists branches_owner_username_idx
  on public.branches (lower(btrim(owner_username)));

-- ----------------------------------------------------------------------------
-- 2) حسابات المالك
--    اسم المستخدم هو المفتاح: كل الفروع اللي بنفس الاسم بتتجمّع على الحساب.
--    كلمة السر بتتخزن بصمتها بس، وبتوصل من تطبيق الفرع (نفس بصمة الفرع).
-- ----------------------------------------------------------------------------
create table if not exists public.owner_accounts (
  id                    uuid primary key default gen_random_uuid(),
  username              text not null,
  username_key          text not null unique,
  password_hash         text,
  shop_id               uuid references public.shops (id) on delete set null,
  created_by_branch_id  uuid references public.branches (id) on delete set null,
  failed_count          integer not null default 0,
  locked_until          timestamptz,
  last_login_at         timestamptz,
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now()
);

alter table public.owner_accounts enable row level security;
-- مفيش أي policy: الحسابات بتتقرا وتتكتب من الدوال بس.

-- ----------------------------------------------------------------------------
-- 3) تريجر: الفرع بيغذّي حساب المالك
--    - أول فرع باسم المستخدم ده بيعمل الحساب وبصمة كلمة السر بتاعته.
--    - الفرع اللي بعده بيتلحق بنفس الحساب، وبصمة كلمة السر ما بتتغيّرش من فرع
--      بره متجر الحساب (فرع تاني ما يقدرش يغيّر كلمة سر مالك متجر تاني).
--    - تغيير كلمة السر من فرع جوه نفس المتجر بيحدّثها (المالك بيغيّرها من جهازه).
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.sync_owner_account_from_branch بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'sync_owner_account_from_branch'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.sync_owner_account_from_branch()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_key     text := lower(btrim(coalesce(new.owner_username, '')));
  v_account public.owner_accounts;
begin
  if v_key = '' then
    return new;
  end if;

  select * into v_account
  from public.owner_accounts a
  where a.username_key = v_key;

  if not found then
    insert into public.owner_accounts (
      username, username_key, password_hash, shop_id, created_by_branch_id
    )
    values (
      btrim(new.owner_username), v_key, new.login_password_hash, new.shop_id, new.id
    )
    on conflict (username_key) do nothing;
    return new;
  end if;

  if v_account.shop_id = new.shop_id
     and new.login_password_hash is not null
     and new.login_password_hash is distinct from v_account.password_hash then
    update public.owner_accounts
       set password_hash = new.login_password_hash,
           updated_at = now(),
           failed_count = 0,
           locked_until = null
     where id = v_account.id;
  end if;

  return new;
end;
$$;

drop trigger if exists branches_owner_account_sync on public.branches;
create trigger branches_owner_account_sync
  after insert or update of owner_username, login_password_hash on public.branches
  for each row execute function public.sync_owner_account_from_branch();

-- الفروع اللي اتسجلت باسم مستخدم قبل الملف ده: حسابها بيتعمل دلوقتي
insert into public.owner_accounts (
  username, username_key, password_hash, shop_id, created_by_branch_id
)
select distinct on (lower(btrim(b.owner_username)))
       btrim(b.owner_username),
       lower(btrim(b.owner_username)),
       b.login_password_hash,
       b.shop_id,
       b.id
from public.branches b
where coalesce(btrim(b.owner_username), '') <> ''
order by lower(btrim(b.owner_username)),
         (b.login_password_hash is null),
         b.created_at
on conflict (username_key) do nothing;

-- ----------------------------------------------------------------------------
-- 4) جلسات الموقع
--    نوعين: 'owner' (حساب مالك، بيفتح كل فروعه) و 'branch' (كود فرع، بيفتح فرع واحد).
--    التوكن نفسه ما بيتخزنش، بنخزن بصمته (sha256).
-- ----------------------------------------------------------------------------
create table if not exists public.dashboard_sessions (
  id                uuid primary key default gen_random_uuid(),
  kind              text not null check (kind in ('owner', 'branch')),
  owner_account_id  uuid references public.owner_accounts (id) on delete cascade,
  branch_id         uuid references public.branches (id) on delete cascade,
  token_hash        text not null unique,
  created_at        timestamptz not null default now(),
  expires_at        timestamptz not null,
  last_used_at      timestamptz,
  revoked_at        timestamptz,
  constraint dashboard_sessions_kind_target check (
    (kind = 'owner' and owner_account_id is not null) or
    (kind = 'branch' and branch_id is not null)
  )
);

create index if not exists dashboard_sessions_account_idx
  on public.dashboard_sessions (owner_account_id, created_at desc);
create index if not exists dashboard_sessions_branch_idx
  on public.dashboard_sessions (branch_id, created_at desc);

alter table public.dashboard_sessions enable row level security;
-- مفيش أي policy: الجلسات بتتقرا وتتكتب من الدوال بس.

-- ----------------------------------------------------------------------------
-- 5) الدوال المساعدة
-- ----------------------------------------------------------------------------

-- فروع الجلسة: كل فروع اسم المستخدم، أو الفرع الواحد بتاع جلسة الكود.
-- حارس: نسخة واحدة بس من public.dashboard_session_branch_ids بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_session_branch_ids'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_session_branch_ids(p_token text)
returns uuid[]
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.dashboard_sessions;
begin
  if coalesce(btrim(p_token), '') = '' then
    raise exception 'الجلسة مطلوبة، سجّل دخول تاني' using errcode = '28000';
  end if;

  select * into v_session
  from public.dashboard_sessions s
  where s.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
    and s.revoked_at is null
    and s.expires_at > now();

  if not found then
    raise exception 'الجلسة انتهت، سجّل دخول تاني' using errcode = '28000';
  end if;

  update public.dashboard_sessions set last_used_at = now() where id = v_session.id;

  if v_session.kind = 'branch' then
    return array[v_session.branch_id];
  end if;

  return (
    select coalesce(array_agg(b.id order by b.created_at), '{}'::uuid[])
    from public.branches b
    join public.owner_accounts a on a.id = v_session.owner_account_id
    where lower(btrim(coalesce(b.owner_username, ''))) = a.username_key
  );
end;
$$;

-- نفس الفروع، بس محدودة باللي الموقع طلبه: توكن فرع ما يقدرش يقرا فرع تاني.
-- حارس: نسخة واحدة بس من public.dashboard_scoped_branch_ids بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','uuid[]'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_scoped_branch_ids'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_scoped_branch_ids(p_token text, p_branch_ids uuid[])
returns uuid[]
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_allowed uuid[] := public.dashboard_session_branch_ids(p_token);
  v_wanted  uuid[];
begin
  if p_branch_ids is null or cardinality(p_branch_ids) = 0 then
    return v_allowed;
  end if;
  select coalesce(array_agg(id), '{}'::uuid[]) into v_wanted
  from unnest(p_branch_ids) as id
  where id = any(v_allowed);
  return v_wanted;
end;
$$;

-- توكن عشوائي + بصمته
-- حارس: نسخة واحدة بس من public.dashboard_new_token بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_new_token'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_new_token()
returns text
language sql
volatile
as $$
  select replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '')
$$;

-- ----------------------------------------------------------------------------
-- 6) دخول المالك: اسم المستخدم + كلمة السر
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_login_owner بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_login_owner'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_login_owner(
  p_username text,
  p_password text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account public.owner_accounts;
  v_token   text;
  v_expires timestamptz := now() + interval '12 hours';
  v_generic text := 'اسم المستخدم أو كلمة السر غلط';
  v_branches integer;
begin
  if coalesce(btrim(p_username), '') = '' or coalesce(p_password, '') = '' then
    raise exception 'اسم المستخدم وكلمة السر مطلوبين' using errcode = '22023';
  end if;

  select * into v_account
  from public.owner_accounts a
  where a.username_key = lower(btrim(p_username));

  -- الفشل بيرجع ok=false مش exception، عشان عدّاد المحاولات يتسجل فعلًا
  if not found then
    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  if v_account.password_hash is null then
    return jsonb_build_object(
      'ok', false,
      'error', 'الحساب ده لسه ما اتظبطتلوش كلمة سر. افتح إعدادات الجهاز الرئيسي في الفرع، وفي «حساب المالك على الموقع» اكتب اسم المستخدم ده وكلمة السر.'
    );
  end if;

  if v_account.locked_until is not null and v_account.locked_until > now() then
    return jsonb_build_object(
      'ok', false,
      'error', 'محاولات كتير غلط. جرّب تاني بعد ربع ساعة.',
      'locked_until', v_account.locked_until
    );
  end if;

  if extensions.crypt(p_password, v_account.password_hash) <> v_account.password_hash then
    update public.owner_accounts
       set failed_count = case
             when failed_count + 1 >= 5 then 0
             else failed_count + 1
           end,
           locked_until = case
             when failed_count + 1 >= 5 then now() + interval '15 minutes'
             else locked_until
           end
     where id = v_account.id;

    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  update public.owner_accounts
     set failed_count = 0,
         locked_until = null,
         last_login_at = now()
   where id = v_account.id;

  v_token := public.dashboard_new_token();

  insert into public.dashboard_sessions (kind, owner_account_id, token_hash, expires_at)
  values (
    'owner',
    v_account.id,
    encode(extensions.digest(v_token, 'sha256'), 'hex'),
    v_expires
  );

  delete from public.dashboard_sessions
  where owner_account_id = v_account.id
    and expires_at < now() - interval '7 days';

  select count(*) into v_branches
  from public.branches b
  where lower(btrim(coalesce(b.owner_username, ''))) = v_account.username_key;

  return jsonb_build_object(
    'ok', true,
    'kind', 'owner',
    'token', v_token,
    'expires_at', v_expires,
    'username', v_account.username,
    'branches', v_branches
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 7) دخول الفرع: كود + كلمة سر (لللي ما كتبش اسم مستخدم)
--    نفس بصمة كلمة السر وحماية المحاولات اللي في الفرع، وجلسة نوعها 'branch'.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_login_branch بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_login_branch'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_login_branch(
  p_code     text,
  p_password text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch  public.branches;
  v_shop    public.shops;
  v_token   text;
  v_expires timestamptz := now() + interval '12 hours';
  v_generic text := 'كود الفرع أو كلمة السر غلط';
begin
  if coalesce(btrim(p_code), '') = '' or coalesce(p_password, '') = '' then
    raise exception 'كود الفرع وكلمة السر مطلوبين' using errcode = '22023';
  end if;

  select * into v_branch
  from public.branches b
  where upper(coalesce(b.code, '')) = upper(btrim(p_code))
  limit 1;

  if not found or v_branch.login_password_hash is null then
    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  if v_branch.login_locked_until is not null and v_branch.login_locked_until > now() then
    return jsonb_build_object(
      'ok', false,
      'error', 'محاولات كتير غلط. جرّب تاني بعد ربع ساعة.',
      'locked_until', v_branch.login_locked_until
    );
  end if;

  if extensions.crypt(p_password, v_branch.login_password_hash) <> v_branch.login_password_hash then
    update public.branches
       set login_failed_count = case
             when login_failed_count + 1 >= 5 then 0
             else login_failed_count + 1
           end,
           login_locked_until = case
             when login_failed_count + 1 >= 5 then now() + interval '15 minutes'
             else login_locked_until
           end
     where id = v_branch.id;

    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  select * into v_shop from public.shops s where s.id = v_branch.shop_id;

  update public.branches
     set login_failed_count = 0,
         login_locked_until = null
   where id = v_branch.id;

  v_token := public.dashboard_new_token();

  insert into public.dashboard_sessions (kind, branch_id, token_hash, expires_at)
  values (
    'branch',
    v_branch.id,
    encode(extensions.digest(v_token, 'sha256'), 'hex'),
    v_expires
  );

  delete from public.dashboard_sessions
  where branch_id = v_branch.id
    and expires_at < now() - interval '7 days';

  return jsonb_build_object(
    'ok', true,
    'kind', 'branch',
    'token', v_token,
    'expires_at', v_expires,
    'username', null,
    'branch', jsonb_build_object(
      'id', v_branch.id,
      'name', v_branch.name,
      'code', v_branch.code,
      'currency', v_branch.currency
    ),
    'shop', jsonb_build_object('name', v_shop.name, 'code', v_shop.code),
    'branches', 1
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 8) بيانات الجلسة (الموقع بيتأكد بيها من التوكن المحفوظ)
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_session_info بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_session_info'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_session_info(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.dashboard_sessions;
  v_account public.owner_accounts;
  v_branch  public.branches;
  v_ids     uuid[];
begin
  v_ids := public.dashboard_session_branch_ids(p_token);

  select * into v_session
  from public.dashboard_sessions s
  where s.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
    and s.revoked_at is null
    and s.expires_at > now();

  if v_session.kind = 'owner' then
    select * into v_account from public.owner_accounts a where a.id = v_session.owner_account_id;
    return jsonb_build_object(
      'ok', true,
      'kind', 'owner',
      'username', v_account.username,
      'expires_at', v_session.expires_at,
      'branches', cardinality(v_ids)
    );
  end if;

  select * into v_branch from public.branches b where b.id = v_session.branch_id;
  return jsonb_build_object(
    'ok', true,
    'kind', 'branch',
    'username', null,
    'branch', jsonb_build_object(
      'id', v_branch.id,
      'name', v_branch.name,
      'code', v_branch.code,
      'currency', v_branch.currency
    ),
    'expires_at', v_session.expires_at,
    'branches', 1
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 9) خروج
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_logout بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_logout'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_logout(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  update public.dashboard_sessions
     set revoked_at = now()
   where token_hash = encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex')
     and revoked_at is null;

  get diagnostics v_count = row_count;
  return jsonb_build_object('ok', true, 'revoked', v_count);
end;
$$;

-- ----------------------------------------------------------------------------
-- 10) القراءة: الفروع
--     كل أعمدة الفرع ما عدا مفتاح الرفع وأعمدة كلمة السر.
--     (بنشيل بالاسم مش بنعدّد الأعمدة، عشان أي عمود جديد على branches يظهر
--      للموقع من غير ما نلمس الدالة، والمفاتيح ما تتسرّبش.)
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_branches بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_branches'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_branches(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ids uuid[] := public.dashboard_session_branch_ids(p_token);
begin
  return coalesce((
    select jsonb_agg(
             to_jsonb(b)
               - 'ingest_key'
               - 'login_password_hash'
               - 'login_password_updated_at'
               - 'login_failed_count'
               - 'login_locked_until'
             order by b.created_at
           )
    from public.branches b
    where b.id = any(v_ids)
  ), '[]'::jsonb);
end;
$$;

-- ----------------------------------------------------------------------------
-- 11) القراءة: الأيام اللي فيها بيانات
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_days بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','uuid[]','date'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_days'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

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
    select jsonb_agg(jsonb_build_object('branch_id', d.branch_id, 'business_date', d.business_date)
                     order by d.business_date desc)
    from (
      select distinct h.branch_id, h.business_date
      from public.hourly_summaries h
      where h.branch_id = any(v_ids)
        and h.business_date >= p_since
      order by h.business_date desc
      limit 5000
    ) d
  ), '[]'::jsonb);
end;
$$;

-- ----------------------------------------------------------------------------
-- 12) القراءة: يوم واحد (ملخصات الساعة)
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_day بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','uuid[]','date'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_day'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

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
    select jsonb_agg(to_jsonb(h) order by h.bucket_hour)
    from public.hourly_summaries h
    where h.branch_id = any(v_ids)
      and h.business_date = p_date
  ), '[]'::jsonb);
end;
$$;

-- ----------------------------------------------------------------------------
-- 13) القراءة: الترند (مبيعات كل يوم لكل فرع)
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_trend بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','uuid[]','date','date'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_trend'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_trend(
  p_token      text,
  p_branch_ids uuid[],
  p_start      date,
  p_end        date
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
               'branch_id', t.branch_id,
               'business_date', t.business_date,
               'sales_total', t.sales_total
             )
             order by t.business_date
           )
    from (
      select h.branch_id, h.business_date, sum(h.sales_total) as sales_total
      from public.hourly_summaries h
      where h.branch_id = any(v_ids)
        and h.business_date >= p_start
        and h.business_date <= p_end
      group by h.branch_id, h.business_date
    ) t
  ), '[]'::jsonb);
end;
$$;

-- ----------------------------------------------------------------------------
-- 14) القراءة: التشغيل (الموظفين وحضور اليوم)
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_ops بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','uuid[]','date'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_ops'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_ops(
  p_token      text,
  p_branch_ids uuid[],
  p_work_date  date
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ids uuid[] := public.dashboard_scoped_branch_ids(p_token, p_branch_ids);
begin
  return jsonb_build_object(
    'staff', coalesce((
      select jsonb_agg(to_jsonb(s) order by s.name)
      from public.staff s
      where s.branch_id = any(v_ids)
        and s.is_active = true
    ), '[]'::jsonb),
    'attendance', coalesce((
      select jsonb_agg(to_jsonb(a))
      from public.attendance a
      where a.branch_id = any(v_ids)
        and a.work_date = p_work_date
    ), '[]'::jsonb)
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 15) طلب الرفع من الفرع (نفس سلوك request_branch_sync، بس بالتوكن)
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_request_sync بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','uuid[]'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_request_sync'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_request_sync(
  p_token      text,
  p_branch_ids uuid[]
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ids       uuid[] := public.dashboard_scoped_branch_ids(p_token, p_branch_ids);
  v_branch_id uuid;
  v_existing  public.sync_requests;
  v_requested integer := 0;
begin
  foreach v_branch_id in array v_ids loop
    select * into v_existing
    from public.sync_requests r
    where r.branch_id = v_branch_id
      and r.completed_at is null
      and r.requested_at > now() - interval '2 minutes'
    order by r.requested_at desc
    limit 1;

    if found then
      v_requested := v_requested + 1;
      continue;
    end if;

    insert into public.sync_requests (shop_id, branch_id)
    select b.shop_id, b.id from public.branches b where b.id = v_branch_id;

    delete from public.sync_requests
    where branch_id = v_branch_id
      and requested_at < now() - interval '7 days';

    v_requested := v_requested + 1;
  end loop;

  return jsonb_build_object('ok', true, 'requested', v_requested);
end;
$$;

-- ----------------------------------------------------------------------------
-- 16) الصلاحيات
-- ----------------------------------------------------------------------------
revoke all on public.owner_accounts from anon, authenticated;
revoke all on public.dashboard_sessions from anon, authenticated;

revoke all on function public.sync_owner_account_from_branch() from public;
revoke all on function public.dashboard_session_branch_ids(text) from public;
revoke all on function public.dashboard_scoped_branch_ids(text, uuid[]) from public;
revoke all on function public.dashboard_new_token() from public;

revoke all on function public.dashboard_login_owner(text, text) from public;
grant execute on function public.dashboard_login_owner(text, text) to anon, authenticated;

revoke all on function public.dashboard_login_branch(text, text) from public;
grant execute on function public.dashboard_login_branch(text, text) to anon, authenticated;

revoke all on function public.dashboard_session_info(text) from public;
grant execute on function public.dashboard_session_info(text) to anon, authenticated;

revoke all on function public.dashboard_logout(text) from public;
grant execute on function public.dashboard_logout(text) to anon, authenticated;

revoke all on function public.dashboard_branches(text) from public;
grant execute on function public.dashboard_branches(text) to anon, authenticated;

revoke all on function public.dashboard_days(text, uuid[], date) from public;
grant execute on function public.dashboard_days(text, uuid[], date) to anon, authenticated;

revoke all on function public.dashboard_day(text, uuid[], date) from public;
grant execute on function public.dashboard_day(text, uuid[], date) to anon, authenticated;

revoke all on function public.dashboard_trend(text, uuid[], date, date) from public;
grant execute on function public.dashboard_trend(text, uuid[], date, date) to anon, authenticated;

revoke all on function public.dashboard_ops(text, uuid[], date) from public;
grant execute on function public.dashboard_ops(text, uuid[], date) to anon, authenticated;

revoke all on function public.dashboard_request_sync(text, uuid[]) from public;
grant execute on function public.dashboard_request_sync(text, uuid[]) to anon, authenticated;

-- ----------------------------------------------------------------------------
-- 17) تحقق سريع (بيطبع نتيجة، مش بيغيّر حاجة)
-- ----------------------------------------------------------------------------
do $$
declare
  v_cols    integer;
  v_tables  integer;
  v_funcs   integer;
  v_accounts integer;
begin
  select count(*) into v_cols
  from information_schema.columns
  where table_schema = 'public' and table_name = 'branches'
    and column_name in ('owner_username', 'owner_new_account');

  select count(*) into v_tables
  from information_schema.tables
  where table_schema = 'public'
    and table_name in ('owner_accounts', 'dashboard_sessions');

  select count(*) into v_funcs
  from information_schema.routines
  where routine_schema = 'public'
    and routine_name in (
      'dashboard_login_owner', 'dashboard_login_branch', 'dashboard_session_info',
      'dashboard_logout', 'dashboard_branches', 'dashboard_days', 'dashboard_day',
      'dashboard_trend', 'dashboard_ops', 'dashboard_request_sync'
    );

  select count(*) into v_accounts from public.owner_accounts;

  raise notice 'أعمدة اسم المستخدم على branches: % من 2', v_cols;
  raise notice 'الجداول الجديدة: % من 2', v_tables;
  raise notice 'دوال الموقع: % من 10', v_funcs;
  raise notice 'حسابات مالك متزامنة من الفروع: %', v_accounts;
end;
$$;



-- ============================================================================
-- [5/36] egsoft-dashboard-owner-branches.sql
-- ربط المالك بفروعه
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — ربط الفروع بحساب المالك + بروفايل المالك
-- ملف تكميلي آمن لو اتنفّذ أكتر من مرة.
--
-- الفكرة اللي اتأكدت:
--   - المالك بيعمل حساب على الموقع (إيميل + كلمة سر)، وبيكمّل اسمه وموبايله وعنوانه.
--   - بيضيف كل فرع لوحده بكود الفرع + كلمة سر الفرع (اللي تطبيق الفرع بيظهرها).
--   - كود المتجر بيفضل كود تنصيب/بيع، مش حاجة المالك بيستخدمها كل يوم.
--
-- اللي بيضيفه:
--   1) branches.owner_id (الفرع مربوط بحساب مالك، فرع فرع)
--   2) current_owner_branch_ids() و RLS بقت على مستوى الفرع
--   3) attach_branch(code, password): يربط الفرع بالحساب بعد التحقق من كلمة السر
--   4) owner_profiles: الاسم والموبايل والعنوان
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1) ملكية الفرع
-- ----------------------------------------------------------------------------
alter table public.branches add column if not exists owner_id uuid references auth.users (id) on delete set null;

create index if not exists branches_owner_idx on public.branches (owner_id);

-- الفروع القديمة اللي كانت بتتبع متجر مملوك تتزرع لصاحبه
update public.branches b
   set owner_id = s.owner_id
  from public.shops s
 where b.shop_id = s.id
   and b.owner_id is null
   and s.owner_id is not null;

-- ----------------------------------------------------------------------------
-- 2) الفروع اللي المالك بيشوفها: اللي مربوطة بحسابه، أو اللي تحت متجره
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.current_owner_branch_ids بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'current_owner_branch_ids'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.current_owner_branch_ids()
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  select b.id
  from public.branches b
  where b.owner_id = auth.uid()
     or b.shop_id in (select s.id from public.shops s where s.owner_id = auth.uid())
$$;

drop policy if exists branches_owner_read on public.branches;
create policy branches_owner_read on public.branches
  for select to authenticated
  using (
    owner_id = auth.uid()
    or shop_id in (select public.current_owner_shop_ids())
  );

drop policy if exists summaries_owner_read on public.hourly_summaries;
create policy summaries_owner_read on public.hourly_summaries
  for select to authenticated
  using (branch_id in (select public.current_owner_branch_ids()));

drop policy if exists staff_owner_read on public.staff;
create policy staff_owner_read on public.staff
  for select to authenticated
  using (branch_id in (select public.current_owner_branch_ids()));

drop policy if exists attendance_owner_read on public.attendance;
create policy attendance_owner_read on public.attendance
  for select to authenticated
  using (branch_id in (select public.current_owner_branch_ids()));

drop policy if exists sync_requests_owner_read on public.sync_requests;
create policy sync_requests_owner_read on public.sync_requests
  for select to authenticated
  using (branch_id in (select public.current_owner_branch_ids()));

-- ----------------------------------------------------------------------------
-- 3) ربط فرع بحساب المالك بكود الفرع + كلمة سر الفرع
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.attach_branch بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'attach_branch'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.attach_branch(
  p_code     text,
  p_password text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_branch public.branches;
  v_shop   public.shops;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;

  if coalesce(trim(p_code), '') = '' or coalesce(p_password, '') = '' then
    return jsonb_build_object('ok', false, 'error', 'اكتب كود الفرع وكلمة السر');
  end if;

  select * into v_branch
  from public.branches b
  where upper(coalesce(b.code, '')) = upper(trim(p_code))
  limit 1;

  if not found or v_branch.login_password_hash is null then
    return jsonb_build_object('ok', false, 'error', 'كود الفرع أو كلمة السر غلط');
  end if;

  if v_branch.login_locked_until is not null and v_branch.login_locked_until > now() then
    return jsonb_build_object(
      'ok', false,
      'error', 'محاولات كتير غلط على الفرع ده. جرّب تاني بعد ربع ساعة.'
    );
  end if;

  if extensions.crypt(p_password, v_branch.login_password_hash) <> v_branch.login_password_hash then
    update public.branches
       set login_failed_count = case
             when login_failed_count + 1 >= 5 then 0
             else login_failed_count + 1
           end,
           login_locked_until = case
             when login_failed_count + 1 >= 5 then now() + interval '15 minutes'
             else login_locked_until
           end
     where id = v_branch.id;

    return jsonb_build_object('ok', false, 'error', 'كود الفرع أو كلمة السر غلط');
  end if;

  if v_branch.owner_id is not null and v_branch.owner_id <> v_uid then
    return jsonb_build_object(
      'ok', false,
      'error', 'الفرع ده مربوط بحساب تاني. لو الفرع بتاعك، غيّر كلمة سر الفرع من تطبيق الفرع وبعدها اربطه تاني.'
    );
  end if;

  update public.branches
     set owner_id = v_uid,
         login_failed_count = 0,
         login_locked_until = null
   where id = v_branch.id
   returning * into v_branch;

  select * into v_shop from public.shops s where s.id = v_branch.shop_id;

  return jsonb_build_object(
    'ok', true,
    'branch', jsonb_build_object(
      'id', v_branch.id,
      'name', v_branch.name,
      'code', v_branch.code,
      'currency', v_branch.currency,
      'timezone', v_branch.timezone,
      'shop_name', v_shop.name
    )
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 4) بروفايل المالك
-- ----------------------------------------------------------------------------
create table if not exists public.owner_profiles (
  user_id     uuid primary key references auth.users (id) on delete cascade,
  full_name   text,
  mobile      text,
  address     text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

alter table public.owner_profiles enable row level security;

drop policy if exists owner_profiles_self_read on public.owner_profiles;
create policy owner_profiles_self_read on public.owner_profiles
  for select to authenticated
  using (user_id = auth.uid());

drop policy if exists owner_profiles_self_insert on public.owner_profiles;
create policy owner_profiles_self_insert on public.owner_profiles
  for insert to authenticated
  with check (user_id = auth.uid());

drop policy if exists owner_profiles_self_update on public.owner_profiles;
create policy owner_profiles_self_update on public.owner_profiles
  for update to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

grant select, insert, update on public.owner_profiles to authenticated;
revoke all on public.owner_profiles from anon;

-- ----------------------------------------------------------------------------
-- 5) الصلاحيات
-- ----------------------------------------------------------------------------
revoke all on function public.current_owner_branch_ids() from public;
revoke all on function public.current_owner_branch_ids() from anon;
grant execute on function public.current_owner_branch_ids() to authenticated;

revoke all on function public.attach_branch(text, text) from public;
revoke all on function public.attach_branch(text, text) from anon;
grant execute on function public.attach_branch(text, text) to authenticated;

-- ----------------------------------------------------------------------------
-- 6) تحقق
-- ----------------------------------------------------------------------------
do $$
declare
  v_col integer;
  v_tbl integer;
begin
  select count(*) into v_col
  from information_schema.columns
  where table_schema = 'public' and table_name = 'branches' and column_name = 'owner_id';

  select count(*) into v_tbl
  from information_schema.tables
  where table_schema = 'public' and table_name = 'owner_profiles';

  raise notice 'branches.owner_id: %', case when v_col = 1 then 'موجود' else 'ناقص' end;
  raise notice 'owner_profiles: %', case when v_tbl = 1 then 'جاهز' else 'ناقص' end;
end;
$$;



-- ============================================================================
-- [6/36] egsoft-dashboard-sync.sql
-- طلب الرفع من الموقع، وإعادة تعريف ingest_hourly_summary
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
-- حارس: نسخة واحدة بس من public.request_branch_sync بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'request_branch_sync'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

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
-- حارس: نسخة واحدة بس من public.claim_sync_request بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'claim_sync_request'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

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
-- حارس: نسخة واحدة بس من public.ingest_hourly_summary بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','timestamp with time zone','jsonb'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'ingest_hourly_summary'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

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



-- ============================================================================
-- [7/36] egsoft-dashboard-complaints.sql
-- شكاوى العملاء من كود الفاتورة
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — شكاوى العملاء
-- Supabase → SQL Editor → New query → الصق الملف كله → Run
--
-- الملف آمن لو اتنفّذ أكتر من مرة: if not exists / create or replace /
-- drop policy if exists.
--
-- اللي بيعمله بالترتيب:
--   1) عمود branches.complaint_token: التوكن اللي بيتبني عليه رابط صفحة الشكوى
--   2) جدول public.complaints + RLS (المالك بيقرا شكاوى فروعه وبس)
--   3) branch_complaint_link(): تطبيق الفرع بيسأل عن رابطه (بمفتاح الفرع)
--   4) public_complaint_shop() و submit_complaint(): صفحة الشكوى العامة
--   5) branch_complaints() و branch_complaint_read(): صندوق الشكاوى في تطبيق الفرع
--   6) owner_complaints() و owner_complaint_read(): صندوق الشكاوى في لوحة المالك
--
-- الاعتماد: public.current_owner_branch_ids() من egsoft-dashboard-owner-branches.sql
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 0) عنوان الموقع العام: المكان الوحيد اللي بيتغيّر لو الدومين اتغيّر
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.public_site_base بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'public_site_base'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.public_site_base()
returns text
language sql
immutable
set search_path = ''
as $$
  select 'https://egsoft.pages.dev'::text
$$;

grant execute on function public.public_site_base() to anon, authenticated;

-- ----------------------------------------------------------------------------
-- 1) توكن الشكوى لكل فرع
--    التوكن عشوائي مش مبني على كود الفرع، فمحدش يقدر يخمّن رابط فرع تاني.
-- ----------------------------------------------------------------------------
alter table public.branches add column if not exists complaint_token text;

create unique index if not exists branches_complaint_token_idx
  on public.branches (complaint_token)
  where complaint_token is not null;

-- ----------------------------------------------------------------------------
-- 2) جدول الشكاوى
--    rating 1..5 أو null، و reason كود من قايمة ثابتة، و body نص حر، و phone اختياري.
--    read_at فاضي = الشكوى لسه ما اتقريتش. ده اللي بيفرّق المقروء عن غير المقروء
--    في اللوحة وفي التطبيق، وهو مخزّن في القاعدة عشان الحالتين يتفقوا.
-- ----------------------------------------------------------------------------
create table if not exists public.complaints (
  id          uuid primary key default gen_random_uuid(),
  shop_id     uuid not null references public.shops (id) on delete cascade,
  branch_id   uuid not null references public.branches (id) on delete cascade,
  rating      smallint,
  reason      text,
  body        text,
  phone       text,
  created_at  timestamptz not null default now(),
  read_at     timestamptz,
  constraint complaints_rating_range check (rating is null or (rating >= 1 and rating <= 5)),
  constraint complaints_reason_known check (
    reason is null or reason in ('food', 'service', 'wait', 'clean', 'price', 'other')
  )
);

create index if not exists complaints_branch_created_idx
  on public.complaints (branch_id, created_at desc);

create index if not exists complaints_unread_idx
  on public.complaints (branch_id)
  where read_at is null;

alter table public.complaints enable row level security;

-- المالك بيقرا شكاوى فروعه بس. مفيش أي سياسة كتابة:
-- الإدخال والتحديث بيحصلوا من الدوال تحت وبس.
drop policy if exists complaints_owner_read on public.complaints;
create policy complaints_owner_read on public.complaints
  for select to authenticated
  using (branch_id in (select public.current_owner_branch_ids()));

grant select on public.complaints to authenticated;

-- ----------------------------------------------------------------------------
-- 3) رابط الشكوى للفرع: تطبيق الفرع بيسأل بمفتاح الفرع، واللوحة بتولّد التوكن
--    أول مرة وبعدها بترجع نفس الرابط.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.branch_complaint_link بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'branch_complaint_link'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.branch_complaint_link(
  p_branch_id   uuid,
  p_ingest_key  text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch public.branches;
  v_token  text;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  v_token := coalesce(v_branch.complaint_token, '');

  if v_token = '' then
    -- 12 حرف عشوائي؛ بنعيد المحاولة لو صادف توكن موجود (احتمال بعيد جدًا).
    for attempt in 1..5 loop
      v_token := substr(replace(gen_random_uuid()::text, '-', ''), 1, 12);
      begin
        update public.branches b
           set complaint_token = v_token
         where b.id = v_branch.id
           and b.complaint_token is null;
        exit;
      exception when unique_violation then
        v_token := '';
      end;
    end loop;

    select coalesce(b.complaint_token, '') into v_token
    from public.branches b
    where b.id = v_branch.id;
  end if;

  if v_token = '' then
    return jsonb_build_object('ok', false, 'error', 'تعذر تجهيز رابط الشكوى. جرّب تاني.');
  end if;

  return jsonb_build_object(
    'ok', true,
    'token', v_token,
    'url', public.public_site_base() || '/c/' || v_token
  );
end;
$$;

grant execute on function public.branch_complaint_link(uuid, text) to anon, authenticated;

-- ----------------------------------------------------------------------------
-- 4) الصفحة العامة: اسم المكان اللي بيستقبل الزائر، وكام سؤال بس
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.public_complaint_shop بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'public_complaint_shop'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.public_complaint_shop(p_token text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_branch public.branches;
  v_shop   public.shops;
begin
  select * into v_branch
  from public.branches b
  where b.complaint_token = nullif(trim(p_token), '');

  if not found then
    return jsonb_build_object('ok', false, 'error', 'الرابط مش مظبوط.');
  end if;

  select * into v_shop from public.shops s where s.id = v_branch.shop_id;

  return jsonb_build_object(
    'ok', true,
    'shop_name', coalesce(nullif(v_shop.name, ''), 'المكان'),
    'branch_name', coalesce(nullif(v_branch.name, ''), '')
  );
end;
$$;

grant execute on function public.public_complaint_shop(text) to anon, authenticated;

-- ----------------------------------------------------------------------------
-- 5) إرسال الشكوى من الزائر
--    - لازم حاجة واحدة على الأقل: تقييم أو سبب أو كلام.
--    - نفس الكلام من نفس الرقم خلال دقيقتين بيتحسب تكرار، مش شكوى جديدة.
--    - أكتر من 10 شكاوى لنفس الفرع في 10 دقايق بيترفض (حماية من العبث بالكود).
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.submit_complaint بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','integer','text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'submit_complaint'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.submit_complaint(
  p_token   text,
  p_rating  integer default null,
  p_reason  text default null,
  p_body    text default null,
  p_phone   text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch   public.branches;
  v_rating   smallint;
  v_reason   text := nullif(trim(coalesce(p_reason, '')), '');
  v_body     text := nullif(trim(coalesce(p_body, '')), '');
  v_phone    text := nullif(trim(coalesce(p_phone, '')), '');
  v_recent   integer;
  v_duplicate uuid;
  v_new      public.complaints;
begin
  select * into v_branch
  from public.branches b
  where b.complaint_token = nullif(trim(p_token), '');

  if not found then
    return jsonb_build_object('ok', false, 'error', 'الرابط مش مظبوط.');
  end if;

  if p_rating is null then
    v_rating := null;
  elsif p_rating between 1 and 5 then
    v_rating := p_rating::smallint;
  else
    return jsonb_build_object('ok', false, 'error', 'التقييم لازم من 1 لـ 5.');
  end if;

  if v_reason is not null and v_reason not in ('food', 'service', 'wait', 'clean', 'price', 'other') then
    return jsonb_build_object('ok', false, 'error', 'السبب مش معروف.');
  end if;

  if v_body is not null and char_length(v_body) > 1000 then
    v_body := left(v_body, 1000);
  end if;

  if v_phone is not null and char_length(v_phone) > 20 then
    v_phone := left(v_phone, 20);
  end if;

  if v_rating is null and v_reason is null and v_body is null then
    return jsonb_build_object('ok', false, 'error', 'اكتب لنا حاجة صغيرة الأول.');
  end if;

  select count(*) into v_recent
  from public.complaints c
  where c.branch_id = v_branch.id
    and c.created_at > now() - interval '10 minutes';

  if v_recent >= 10 then
    return jsonb_build_object('ok', false, 'error', 'وصلتنا شكاوى كتير دلوقتي. جرّب بعد شوية.');
  end if;

  select c.id into v_duplicate
  from public.complaints c
  where c.branch_id = v_branch.id
    and coalesce(c.rating, 0) = coalesce(v_rating, 0)
    and coalesce(c.reason, '') = coalesce(v_reason, '')
    and coalesce(c.body, '') = coalesce(v_body, '')
    and coalesce(c.phone, '') = coalesce(v_phone, '')
    and c.created_at > now() - interval '2 minutes'
  order by c.created_at desc
  limit 1;

  if found then
    return jsonb_build_object('ok', true, 'duplicate', true, 'id', v_duplicate);
  end if;

  insert into public.complaints (shop_id, branch_id, rating, reason, body, phone)
  values (v_branch.shop_id, v_branch.id, v_rating, v_reason, v_body, v_phone)
  returning * into v_new;

  return jsonb_build_object('ok', true, 'duplicate', false, 'id', v_new.id, 'created_at', v_new.created_at);
end;
$$;

grant execute on function public.submit_complaint(text, integer, text, text, text) to anon, authenticated;

-- ----------------------------------------------------------------------------
-- 6) صندوق الشكاوى في تطبيق الفرع (بيتفتح بمفتاح الفرع زي باقي نداءات الرفع)
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.branch_complaints بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','integer'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'branch_complaints'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.branch_complaints(
  p_branch_id   uuid,
  p_ingest_key  text,
  p_limit       integer default 60
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch public.branches;
  v_limit  integer := least(greatest(coalesce(p_limit, 60), 1), 200);
  v_unread integer;
  v_rows   jsonb;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  select count(*) into v_unread
  from public.complaints c
  where c.branch_id = v_branch.id
    and c.read_at is null;

  select coalesce(jsonb_agg(to_jsonb(t) order by t.created_at desc), '[]'::jsonb) into v_rows
  from (
    select c.id, c.rating, c.reason, c.body, c.phone, c.created_at, c.read_at
    from public.complaints c
    where c.branch_id = v_branch.id
    order by c.created_at desc
    limit v_limit
  ) t;

  return jsonb_build_object('ok', true, 'unread', v_unread, 'rows', v_rows);
end;
$$;

grant execute on function public.branch_complaints(uuid, text, integer) to anon, authenticated;

-- حارس: نسخة واحدة بس من public.branch_complaint_read بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','uuid'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'branch_complaint_read'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.branch_complaint_read(
  p_branch_id      uuid,
  p_ingest_key     text,
  p_complaint_id   uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch public.branches;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  update public.complaints c
     set read_at = coalesce(c.read_at, now())
   where c.id = p_complaint_id
     and c.branch_id = v_branch.id;

  return jsonb_build_object('ok', found);
end;
$$;

grant execute on function public.branch_complaint_read(uuid, text, uuid) to anon, authenticated;

-- ----------------------------------------------------------------------------
-- 7) صندوق الشكاوى في لوحة المالك (حساب المالك، كل فروعه)
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.owner_complaints بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['integer'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'owner_complaints'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.owner_complaints(p_limit integer default 100)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_limit  integer := least(greatest(coalesce(p_limit, 100), 1), 300);
  v_unread integer;
  v_rows   jsonb;
begin
  if auth.uid() is null then
    return jsonb_build_object('ok', false, 'error', 'لازم تسجل دخول الأول.');
  end if;

  select count(*) into v_unread
  from public.complaints c
  where c.branch_id in (select public.current_owner_branch_ids())
    and c.read_at is null;

  select coalesce(jsonb_agg(to_jsonb(t) order by t.created_at desc), '[]'::jsonb) into v_rows
  from (
    select c.id, c.branch_id, coalesce(b.name, '') as branch_name, c.rating, c.reason,
           c.body, c.phone, c.created_at, c.read_at
    from public.complaints c
    join public.branches b on b.id = c.branch_id
    where c.branch_id in (select public.current_owner_branch_ids())
    order by c.created_at desc
    limit v_limit
  ) t;

  return jsonb_build_object('ok', true, 'unread', v_unread, 'rows', v_rows);
end;
$$;

grant execute on function public.owner_complaints(integer) to authenticated;

-- حارس: نسخة واحدة بس من public.owner_complaint_read بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'owner_complaint_read'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.owner_complaint_read(p_complaint_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'لازم تسجل دخول الأول.');
  end if;

  update public.complaints c
     set read_at = coalesce(c.read_at, now())
   where c.id = p_complaint_id
     and c.branch_id in (select public.current_owner_branch_ids());

  return jsonb_build_object('ok', found);
end;
$$;

grant execute on function public.owner_complaint_read(uuid) to authenticated;



-- ============================================================================
-- [8/36] egsoft-dashboard-table-qr.sql
-- طاولات الفرع وأكواد QR، app_settings، device_audit
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — أكواد QR للطاولات
-- ملف تكميلي للمشروع اللي اتشغّل عليه egsoft-dashboard-schema.sql قبل كده.
-- آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) جدول dining_tables: كل طاولة في الفرع، ولها توكن واحد بيخصها
--   2) new_table_token / table_url: التوكن والرابط اللي الكود بيوصّل عليه
--   3) assert_branch_device: الجهاز المعتمد للفرع (بيستعمله الرفع كله)
--   4) sync_dining_tables: تطبيق الفرع بيبعت أرقام طاولاته، والدالة بترجّع كل
--      طاولات الفرع بأكوادها
--
-- القاعدة اللي الملف ده موجود عشانها:
--   كود QR بيتطبع على ورق وبيتلزق على الطاولة، فمينفعش يتغيّر أبدًا. التوكن
--   بيتولد مرة واحدة وقت إنشاء صف الطاولة، وبيتخزن في الصف، والدالة ما بتعملش
--   update لأي صف موجود: لو الطاولة موجودة، بتتساب زي ما هي. أي تعديل على
--   الدالة لازم يحافظ على ده، ولو محتاج توقف طاولة استعمل is_active = false
--   وماتمسحش الصف، لأن المسح بيخلي الإنشاء الجاي يطلع توكن جديد.
--
-- اتنقل من المشروع الشغال يوم 2026-12-28. أي تغيير هنا لازم يتنفّذ على المشروع
-- كمان، والعكس.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1) إعدادات الموقع: table_url بيقرا منها عنوان الموقع
-- ----------------------------------------------------------------------------
create table if not exists public.app_settings (
  key        text primary key,
  value      text not null,
  updated_at timestamptz not null default now()
);

-- مطلوب للروابط اللي بتتحط في الأكواد، مثال: https://egsoft.pages.dev
-- لو سبته فاضي، الأكواد هتطلع من غير رابط، والتطبيق هيقول إن مفيش أكواد تتطبع.
insert into public.app_settings (key, value)
values ('public_site_url', '')
on conflict (key) do nothing;

-- ----------------------------------------------------------------------------
-- 2) سجل أجهزة الفرع: أول جهاز بيرفع على الفرع بيتربط بيه
-- ----------------------------------------------------------------------------
create table if not exists public.device_audit (
  id           bigint generated always as identity primary key,
  branch_id    uuid not null references public.branches (id) on delete cascade,
  request_id   uuid,
  action       text not null,
  actor_id     uuid,
  actor_email  text,
  at           timestamptz not null default now(),
  detail       jsonb
);

alter table public.branches add column if not exists approved_machine_id    text;
alter table public.branches add column if not exists approved_machine_label text;
alter table public.branches add column if not exists approved_at            timestamptz;
alter table public.branches add column if not exists handed_over_at         timestamptz;
alter table public.branches add column if not exists handed_over_to_machine_id text;
alter table public.branches add column if not exists handed_over_request_id uuid;

-- ----------------------------------------------------------------------------
-- 3) الطاولات: صف واحد لكل طاولة، والتوكن بيتولد مرة واحدة وبيتخزن
-- ----------------------------------------------------------------------------
create table if not exists public.dining_tables (
  id         uuid primary key default gen_random_uuid(),
  branch_id  uuid not null references public.branches (id) on delete cascade,
  label      text not null,
  qr_token   text not null unique,
  is_active  boolean not null default true,
  created_at timestamptz not null default now(),
  -- رقم الطاولة فريد داخل الفرع: عشان كده نفس الرقم بيرجع لنفس الصف ونفس الكود.
  constraint dining_tables_branch_id_label_key unique (branch_id, label)
);

alter table public.dining_tables enable row level security;
revoke all on public.dining_tables from anon, authenticated;
grant all on public.dining_tables to service_role;

comment on table public.dining_tables is
  'طاولات الفرع وأكوادها. التوكن بيتولد مرة واحدة ومابيتغيّرش: الكود بيتطبع ويلزق على الطاولة.';
comment on column public.dining_tables.qr_token is
  'توكن عشوائي ثابت للطاولة. ممنوع يتجدد أو يتغيّر لأي صف موجود.';

-- ----------------------------------------------------------------------------
-- 4) التوكن والرابط
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.new_table_token بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'new_table_token'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.new_table_token()
 returns text
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_alphabet constant text := 'abcdefghjkmnpqrstuvwxyz23456789';
  v_out      text := '';
  i          integer;
begin
  for i in 1..10 loop
    v_out := v_out || substr(v_alphabet, 1 + floor(random() * length(v_alphabet))::int, 1);
  end loop;
  return v_out;
end;
$function$;

-- حارس: نسخة واحدة بس من public.table_url بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'table_url'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.table_url(p_token text)
 returns text
 language sql
 stable
 security definer
 set search_path to ''
as $function$
  select rtrim((select s.value from public.app_settings s where s.key = 'public_site_url'), '/')
         || '/#/t/' || coalesce(p_token, '')
$function$;

revoke all on function public.new_table_token() from public, anon, authenticated;
revoke all on function public.table_url(text) from public, anon, authenticated;
grant execute on function public.new_table_token() to service_role;
grant execute on function public.table_url(text) to service_role;

-- ----------------------------------------------------------------------------
-- 5) الجهاز المعتمد للفرع
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.assert_branch_device بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'assert_branch_device'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.assert_branch_device(p_branch_id uuid, p_machine_id text)
 returns void
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_approved text;
  v_machine  text := trim(coalesce(p_machine_id, ''));
begin
  select b.approved_machine_id into v_approved
  from public.branches b
  where b.id = p_branch_id;

  if exists (select 1 from public.branches b where b.id = p_branch_id and b.handed_over_at is not null) then
    raise exception 'الفرع ده اتسلّم لجهاز تاني ومابقاش بيستقبل رفع.' using errcode = 'DVC01';
  end if;

  -- أول تنصيب: أول جهاز بيرفع على الفرع بيتربط على طول.
  if coalesce(v_approved, '') = '' then
    update public.branches
       set approved_machine_id = v_machine,
           approved_at = now()
     where id = p_branch_id
       and coalesce(approved_machine_id, '') = '';

    insert into public.device_audit (branch_id, action, actor_email, detail)
    values (p_branch_id, 'first_bind', null, jsonb_build_object('machine_id', v_machine));

    return;
  end if;

  if v_approved <> v_machine then
    raise exception 'الجهاز ده مش معتمد للرفع من الفرع ده.' using errcode = 'DVC01';
  end if;
end;
$function$;

revoke all on function public.assert_branch_device(uuid, text) from public, anon, authenticated;
grant execute on function public.assert_branch_device(uuid, text) to service_role;

-- ----------------------------------------------------------------------------
-- 6) الأكواد نفسها
--    التطبيق بيبعت أرقام طاولات الفرع، والدالة بتنشئ الناقص بس وترجّع كل
--    طاولات الفرع بترتيب الأرقام (2 قبل 10). الصفوف الموجودة مابتتلمسش، فالكود
--    اللي اتطبع قبل كده بيفضل زي ما هو.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.sync_dining_tables بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','text','text[]'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'sync_dining_tables'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.sync_dining_tables(p_branch_id uuid, p_ingest_key text, p_machine_id text, p_labels text[])
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_branch  public.branches;
  v_label   text;
  v_labels  text[] := '{}';
  v_created integer := 0;
  v_tables  jsonb;
  v_token   text;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  -- الأسماء: trim، بدون فاضي، بدون تكرار، وبحد أقصى 200 ترابيزة
  foreach v_label in array coalesce(p_labels, '{}') loop
    v_label := left(trim(coalesce(v_label, '')), 40);
    continue when v_label = '';
    continue when v_label = any (v_labels);
    v_labels := v_labels || v_label;
    exit when array_length(v_labels, 1) >= 200;
  end loop;

  -- إنشاء الناقص بس
  foreach v_label in array v_labels loop
    if not exists (
      select 1 from public.dining_tables d
      where d.branch_id = v_branch.id and d.label = v_label
    ) then
      loop
        v_token := public.new_table_token();
        exit when not exists (select 1 from public.dining_tables d where d.qr_token = v_token);
      end loop;

      insert into public.dining_tables (branch_id, label, qr_token)
      values (v_branch.id, v_label, v_token)
      on conflict (branch_id, label) do nothing;

      if found then
        v_created := v_created + 1;
      end if;
    end if;
  end loop;

  -- كل ترابيزات الفرع، بترتيب الأرقام لو فيه أرقام (2 قبل 10)
  select coalesce(jsonb_agg(jsonb_build_object(
           'label', t.label,
           'token', t.qr_token,
           'url', public.table_url(t.qr_token),
           'active', t.is_active
         ) order by
           coalesce(nullif(regexp_replace(t.label, '\D', '', 'g'), '')::bigint, 9223372036854775807),
           t.label), '[]'::jsonb)
  into v_tables
  from public.dining_tables t
  where t.branch_id = v_branch.id;

  return jsonb_build_object('ok', true, 'created', v_created, 'tables', v_tables);
end;
$function$;

revoke all on function public.sync_dining_tables(uuid, text, text, text[]) from public;
grant execute on function public.sync_dining_tables(uuid, text, text, text[]) to anon, authenticated, service_role;

comment on function public.sync_dining_tables(uuid, text, text, text[]) is
  'أكواد QR لطاولات الفرع. بتنشئ الناقص بس ومابتغيّرش توكن أي طاولة موجودة: الأكواد بتتطبع وتتلزق على الطاولات.';



-- ============================================================================
-- [9/36] egsoft-dashboard-table-orders.sql
-- طلبات الطاولات: claim/decide/release
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — طلبات الطاولات من كود QR (ناحية الكاشير)
-- ملف تكميلي للمشروع اللي اتشغّل عليه egsoft-dashboard-table-qr.sql قبل كده.
-- آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) جدول table_orders: الطلب اللي العميل بعته من صفحة طاولته
--   2) claim_next_table_order: التطبيق بيسأل: في طلب مستني؟
--   3) decide_table_order: القبول أو الرفض، ورقم الفاتورة في التطبيق مع القبول
--   4) release_table_order: الطلب يرجع للطابور بدل ما يعلق على جهاز
--   5) عمود branches.table_order_ttl_seconds: مدة صلاحية الطلب
--
-- القواعد اللي الملف ده موجود عشانها:
--   • القرار بيحصل مرة واحدة: الطلب اللي اتقرر مابيتقررش تاني.
--   • القبول من غير رقم أوردر من التطبيق مش قبول، عشان مايبقاش فيه طلب مقبول
--     ومش موجود في الكاشير.
--   • كود رفض الطاولة واحد من خمسة، والجملة اللي العميل بيشوفها مربوطة بالكود.
--   • الطلب المنتهي بيتقفل لوحده، والطلب المقفول مابيتعدلش.
--   • استعمال الطاولة بيوقف بـ is_active = false ومابيمسحش الصف، لأن المسح
--     بيخلي الإنشاء الجاي يطلع توكن جديد والكود الملزوق على الطاولة يبوظ.
--
-- اتنقل من المشروع الشغال يوم 2026-12-28. أي تغيير هنا لازم يتنفّذ على المشروع
-- كمان، والعكس.
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- 1) مدة صلاحية طلب الطاولة (بالثواني)
-- ----------------------------------------------------------------------------
alter table public.branches
  add column if not exists table_order_ttl_seconds integer not null default 300;

-- ----------------------------------------------------------------------------
-- 2) الطلبات
-- ----------------------------------------------------------------------------
create table if not exists public.table_orders (
  id             uuid primary key default gen_random_uuid(),
  branch_id      uuid not null references public.branches (id) on delete cascade,
  table_id       uuid not null references public.dining_tables (id) on delete cascade,
  -- مفتاح بيتولّد للعميل عشان يتابع طلبه من غير ما يشوف طلبات غيره
  client_key     text not null,
  status         text not null default 'pending'
                   check (status in ('pending', 'accepted', 'refused', 'expired')),
  items          jsonb not null,
  lines_count    integer not null,
  units_count    integer not null,
  total          numeric(12, 2) not null,
  currency       text not null,
  note           text,
  app_order_no   text,
  refuse_code    text,
  refuse_reason  text,
  -- بصمة العنوان، مش العنوان نفسه
  ip_hash        text,
  created_at     timestamptz not null default now(),
  expires_at     timestamptz not null,
  claimed_at     timestamptz,
  claimed_by     text,
  decided_at     timestamptz,
  decided_by     text,
  refuse_note    text,
  service_amount numeric(12, 2) not null default 0,
  tax_amount     numeric(12, 2) not null default 0,
  table_open     boolean
);

create index if not exists table_orders_pending_idx
  on public.table_orders (branch_id, created_at) where status = 'pending';
create index if not exists table_orders_table_idx
  on public.table_orders (table_id, created_at desc);

alter table public.table_orders enable row level security;
revoke all on public.table_orders from anon, authenticated;
grant all on public.table_orders to service_role;

comment on table public.table_orders is
  'طلبات الطاولات من كود QR. القرار بيحصل مرة واحدة، والطلب المنتهي بيتقفل لوحده.';

-- ----------------------------------------------------------------------------
-- 3) التطبيق بيسأل عن الطلب المستني
--    الطلبات اللي فات وقتها بتتقفل هنا، والطلب اللي جهاز سابه من غير قرار
--    بيرجع للطابور بعد 90 ثانية.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.claim_next_table_order بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'claim_next_table_order'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.claim_next_table_order(p_branch_id uuid, p_ingest_key text, p_device_id text default null, p_machine_id text default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_branch  public.branches;
  v_order   public.table_orders;
  v_table   public.dining_tables;
  v_pending integer;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  -- الطلبات اللي فات وقتها بتتقفل لوحدها
  update public.table_orders o
     set status = 'expired', decided_at = now()
   where o.branch_id = v_branch.id
     and o.status = 'pending'
     and o.expires_at < now();

  select * into v_order
  from public.table_orders o
  where o.branch_id = v_branch.id
    and o.status = 'pending'
    and o.expires_at > now()
    and (o.claimed_at is null or o.claimed_at < now() - interval '90 seconds')
  order by o.created_at
  limit 1
  for update skip locked;

  if not found then
    select count(*) into v_pending
    from public.table_orders o
    where o.branch_id = v_branch.id and o.status = 'pending' and o.expires_at > now();

    return jsonb_build_object('ok', true, 'order', null, 'pending_count', coalesce(v_pending, 0));
  end if;

  update public.table_orders
     set claimed_at = now(), claimed_by = nullif(trim(coalesce(p_device_id, '')), '')
   where id = v_order.id;

  select * into v_table from public.dining_tables d where d.id = v_order.table_id;

  select count(*) into v_pending
  from public.table_orders o
  where o.branch_id = v_branch.id and o.status = 'pending' and o.expires_at > now();

  return jsonb_build_object(
    'ok', true,
    'pending_count', coalesce(v_pending, 0),
    'order', jsonb_build_object(
      'id', v_order.id,
      'table_label', v_table.label,
      'items', v_order.items,
      'lines_count', v_order.lines_count,
      'units_count', v_order.units_count,
      'total', v_order.total,
      'service_amount', coalesce(v_order.service_amount, 0),
      'tax_amount', coalesce(v_order.tax_amount, 0),
      'currency', v_order.currency,
      'note', v_order.note,
      'created_at', v_order.created_at,
      'expires_at', v_order.expires_at
    )
  );
end;
$function$;

-- ----------------------------------------------------------------------------
-- 4) القرار
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.decide_table_order بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','uuid','boolean','text','text','text','text','boolean'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'decide_table_order'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.decide_table_order(p_branch_id uuid, p_ingest_key text, p_order_id uuid, p_accept boolean, p_app_order_no text default null, p_refuse_code text default null, p_refuse_reason text default null, p_machine_id text default null, p_table_open boolean default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_branch public.branches;
  v_order  public.table_orders;
  v_code   text := lower(trim(coalesce(p_refuse_code, 'other')));
  v_note   text := nullif(left(trim(coalesce(p_refuse_reason, '')), 200), '');
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  select * into v_order
  from public.table_orders o
  where o.id = p_order_id and o.branch_id = v_branch.id
  for update;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'الطلب مش موجود.');
  end if;

  if v_order.status <> 'pending' then
    return jsonb_build_object('ok', false, 'error', 'الطلب ده اتقرر خلاص.', 'status', v_order.status);
  end if;

  if v_order.expires_at < now() then
    update public.table_orders set status = 'expired', decided_at = now() where id = v_order.id;
    return jsonb_build_object('ok', false, 'error', 'وقت الطلب فات.', 'status', 'expired');
  end if;

  if p_accept then
    -- القبول من غير رقم أوردر من التطبيق مش قبول
    if nullif(trim(coalesce(p_app_order_no, '')), '') is null then
      return jsonb_build_object('ok', false, 'error', 'رقم الأوردر في التطبيق مطلوب مع القبول.');
    end if;

    update public.table_orders
       set status = 'accepted',
           app_order_no = trim(p_app_order_no),
           table_open = coalesce(p_table_open, table_open),
           decided_at = now()
     where id = v_order.id;

    return jsonb_build_object('ok', true, 'status', 'accepted', 'app_order_no', trim(p_app_order_no));
  end if;

  -- الرفض بكود من خمسة بس. النص اللي العميل بيشوفه مكتوب في صفحة الطلب نفسها
  -- ومربوط بالكود، عشان الكلام اللي بيوصله يبقى واحد دايمًا.
  -- سبب الكاشير الحر بيتخزن للمراجعة، ومش بيتبعت للعميل.
  v_code := case v_code
              when 'sold_out'   then 'sold_out'
              when 'table_busy' then 'table_busy'
              when 'closed'     then 'closed'
              when 'duplicate'  then 'duplicate'
              else 'other'
            end;

  update public.table_orders
     set status = 'refused',
         refuse_code = v_code,
         refuse_note = v_note,
         table_open = coalesce(p_table_open, table_open),
         decided_at = now()
   where id = v_order.id;

  return jsonb_build_object('ok', true, 'status', 'refused', 'refuse_code', v_code);
end;
$function$;

-- ----------------------------------------------------------------------------
-- 5) إرجاع الطلب للطابور
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.release_table_order بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','uuid','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'release_table_order'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.release_table_order(p_branch_id uuid, p_ingest_key text, p_order_id uuid, p_machine_id text default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_branch public.branches;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  update public.table_orders
     set claimed_at = null, claimed_by = null
   where id = p_order_id and branch_id = v_branch.id and status = 'pending';

  return jsonb_build_object('ok', true);
end;
$function$;

grant execute on function public.claim_next_table_order(uuid, text, text, text) to anon, authenticated, service_role;
grant execute on function public.decide_table_order(uuid, text, uuid, boolean, text, text, text, text, boolean) to anon, authenticated, service_role;
grant execute on function public.release_table_order(uuid, text, uuid, text) to anon, authenticated, service_role;

commit;



-- ============================================================================
-- [10/36] egsoft-dashboard-table-ordering.sql
-- منيو الموقع، صفحة الطاولة، إرسال الطلب، إدارة الطاولات
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — صفحة طاولة العميل والمنيو (ناحية الموقع)
-- ملف تكميلي للمشروع اللي اتشغّل عليه egsoft-dashboard-table-qr.sql
-- وegsoft-dashboard-table-orders.sql قبل كده.
-- آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) جداول المنيو اللي الموقع بيقرا منه: menus وmenu_categories وmenu_items
--      وmenu_variants
--   2) public_requests مع request_ip وrate_ok: حد المحاولات لكل عنوان
--   3) table_menu: منيو الفرع زي ما صفحة الطاولة بتعرضه
--   4) public_table: صفحة الطاولة نفسها (بتتفتح من كود QR)
--   5) submit_table_order وtable_order_status: العميل بيبعت طلبه ويتابع قراره
--   6) purge_table_orders: تنظيف الطلبات القديمة
--   7) إدارة الطاولات من لوحة المالك: list_dining_tables وcreate_dining_table
--      وset_dining_table_active وregenerate_table_token
--
-- القواعد اللي الملف ده موجود عشانها:
--   • السعر والاسم بيتقروا من منيو الموقع، مش من اللي العميل بعته.
--   • لو الإجمالي اللي العميل شافه اتغير، الطلب بيترفض ويترجع له الأسعار الجديدة.
--   • الطلب بيرجع برقم عشوائي (client_key)، والعميل بيشوف طلبه هو بس.
--   • استعمال الطاولة بيتوقف بـ is_active = false. regenerate_table_token موجودة
--     للطاولة اللي كودها اتحرق (حد صوّره ونشره)، ومابتنشاش من حالها أبدًا.
--   • طاولة الكود مش شغالة أو المنيو مش منشور: رسالة عربية مفهومة، مش صفحة فاضية.
--
-- اتنقل من المشروع الشغال يوم 2026-12-28. أي تغيير هنا لازم يتنفّذ على المشروع
-- كمان، والعكس.
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- 0) الإضافات اللي البصمة بتعتمد عليها
-- ----------------------------------------------------------------------------
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

-- ----------------------------------------------------------------------------
-- 1) منيو الفرع زي ما التطبيق رفعه
-- ----------------------------------------------------------------------------
create table if not exists public.menus (
  branch_id         uuid primary key references public.branches (id) on delete cascade,
  shop_id           uuid not null references public.shops (id) on delete cascade,
  menu_revision     bigint not null default 0,
  currency          text not null default 'EGP',
  is_published      boolean not null default true,
  note              text,
  source_updated_at timestamptz,
  received_at       timestamptz not null default now()
);

create table if not exists public.menu_categories (
  id          uuid primary key default gen_random_uuid(),
  branch_id   uuid not null references public.branches (id) on delete cascade,
  -- معرّف القسم في تطبيق الفرع، مش مفتاح أجنبي
  category_id text not null,
  name        text not null,
  description text,
  sort        integer not null default 0,
  available   boolean not null default true,
  constraint menu_categories_branch_id_category_id_key unique (branch_id, category_id)
);

create table if not exists public.menu_items (
  id           uuid primary key default gen_random_uuid(),
  branch_id    uuid not null references public.branches (id) on delete cascade,
  category_id  text not null,
  item_id      text not null,
  name         text not null,
  description  text,
  price        numeric(12, 2) not null default 0,
  available    boolean not null default true,
  sort         integer not null default 0,
  image_url    text,
  service_rate numeric(6, 2) not null default 0,
  tax_rate     numeric(6, 2) not null default 0,
  constraint menu_items_branch_id_item_id_key unique (branch_id, item_id)
);

create index if not exists menu_items_branch_idx on public.menu_items (branch_id, category_id, sort);

create table if not exists public.menu_variants (
  id         uuid primary key default gen_random_uuid(),
  branch_id  uuid not null references public.branches (id) on delete cascade,
  item_id    text not null,
  variant_id text not null,
  name       text not null,
  price      numeric(12, 2) not null default 0,
  sort       integer not null default 0,
  available  boolean not null default true,
  constraint menu_variants_branch_id_item_id_variant_id_key unique (branch_id, item_id, variant_id)
);

create index if not exists menu_variants_branch_idx on public.menu_variants (branch_id, item_id, sort);

alter table public.menus enable row level security;
alter table public.menu_categories enable row level security;
alter table public.menu_items enable row level security;
alter table public.menu_variants enable row level security;
revoke all on public.menus, public.menu_categories, public.menu_items, public.menu_variants from anon, authenticated;
grant all on public.menus, public.menu_categories, public.menu_items, public.menu_variants to service_role;

-- ----------------------------------------------------------------------------
-- 2) حد المحاولات لكل عنوان
-- ----------------------------------------------------------------------------
create table if not exists public.public_requests (
  id   bigint generated always as identity primary key,
  ip   text not null,
  kind text not null,
  at   timestamptz not null default now()
);

create index if not exists public_requests_ip_idx on public.public_requests (ip, at desc);
alter table public.public_requests enable row level security;
revoke all on public.public_requests from anon, authenticated;
grant all on public.public_requests to service_role;

-- حارس: نسخة واحدة بس من public.request_ip بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'request_ip'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.request_ip()
 returns text
 language plpgsql
 stable
as $function$
declare
  h json;
begin
  begin
    h := current_setting('request.headers', true)::json;
  exception when others then
    return 'unknown';
  end;
  if h is null then
    return 'unknown';
  end if;
  return coalesce(nullif(split_part(coalesce(h ->> 'x-forwarded-for', ''), ',', 1), ''), 'unknown');
end;
$function$;

-- حارس: نسخة واحدة بس من public.rate_ok بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text','integer','integer'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'rate_ok'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.rate_ok(p_key text, p_kind text, p_limit integer, p_window_seconds integer)
 returns boolean
 language plpgsql
 security definer
 set search_path to ''
as $function$
begin
  if (select count(*) from public.public_requests r
       where r.ip = p_key
         and r.kind = p_kind
         and r.at > now() - make_interval(secs => p_window_seconds)) >= p_limit then
    return false;
  end if;

  insert into public.public_requests (ip, kind) values (p_key, p_kind);

  if random() < 0.01 then
    delete from public.public_requests where at < now() - interval '1 day';
  end if;

  return true;
end;
$function$;

revoke all on function public.request_ip() from public, anon, authenticated;
revoke all on function public.rate_ok(text, text, integer, integer) from public, anon, authenticated;
grant execute on function public.request_ip() to service_role;
grant execute on function public.rate_ok(text, text, integer, integer) to service_role;

-- ----------------------------------------------------------------------------
-- 3) منيو الطاولة
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.table_menu بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'table_menu'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.table_menu(p_branch_id uuid)
 returns jsonb
 language sql
 stable
 security definer
 set search_path to ''
as $function$
  select coalesce(jsonb_agg(jsonb_build_object(
           'name', c.name,
           'description', c.description,
           'available', c.available,
           'items', coalesce((
             select jsonb_agg(jsonb_build_object(
                      'id', i.item_id,
                      'name', i.name,
                      'description', i.description,
                      'price', i.price,
                      'available', i.available,
                      'image_url', i.image_url,
                      'service_rate', coalesce(i.service_rate, 0),
                      'tax_rate', coalesce(i.tax_rate, 0),
                      'variants', coalesce((
                        select jsonb_agg(jsonb_build_object(
                                 'id', v.variant_id,
                                 'name', v.name,
                                 'price', v.price,
                                 'available', v.available
                               ) order by v.sort, v.name)
                        from public.menu_variants v
                        where v.branch_id = i.branch_id and v.item_id = i.item_id
                      ), '[]'::jsonb)
                    ) order by i.sort, i.name)
             from public.menu_items i
             where i.branch_id = c.branch_id and i.category_id = c.category_id
           ), '[]'::jsonb)
         ) order by c.sort, c.name), '[]'::jsonb)
  from public.menu_categories c
  where c.branch_id = p_branch_id
$function$;

revoke all on function public.table_menu(uuid) from public, anon, authenticated;
grant execute on function public.table_menu(uuid) to service_role;

-- ----------------------------------------------------------------------------
-- 4) صفحة الطاولة
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.public_table بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'public_table'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.public_table(p_token text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_ip     text := public.request_ip();
  v_table  public.dining_tables;
  v_branch public.branches;
  v_menu   public.menus;
  v_shop   public.shops;
begin
  if not public.rate_ok('ip:' || v_ip, 'table_open', 60, 60) then
    return jsonb_build_object('ok', false, 'error', 'محاولات كتير. استنى دقيقة وجرّب تاني.');
  end if;

  select * into v_table
  from public.dining_tables d
  where d.qr_token = lower(trim(coalesce(p_token, '')));

  if not found or not v_table.is_active then
    return jsonb_build_object('ok', false, 'error', 'الكود ده مش شغال. نده الويتر.');
  end if;

  select * into v_branch from public.branches b where b.id = v_table.branch_id;
  select * into v_menu from public.menus m where m.branch_id = v_branch.id;

  if not found or not v_menu.is_published then
    return jsonb_build_object('ok', false, 'error', 'المنيو مش متاح دلوقتي.');
  end if;

  select * into v_shop from public.shops s where s.id = v_branch.shop_id;

  return jsonb_build_object(
    'ok', true,
    'shop_name', v_shop.name,
    'branch_name', v_branch.name,
    'currency', v_menu.currency,
    'note', v_menu.note,
    'updated_at', coalesce(v_menu.source_updated_at, v_menu.received_at),
    'table_label', v_table.label,
    'table_token', v_table.qr_token,
    'table_url', public.table_url(v_table.qr_token),
    'ordering_open', true,
    'ttl_seconds', greatest(60, coalesce(v_branch.table_order_ttl_seconds, 300)),
    'categories', public.table_menu(v_branch.id)
  );
end;
$function$;

-- ----------------------------------------------------------------------------
-- 5) إرسال الطلب ومتابعته
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.submit_table_order بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','jsonb','text','numeric'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'submit_table_order'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.submit_table_order(p_token text, p_items jsonb, p_note text default null, p_expected_total numeric default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_ip        text := public.request_ip();
  v_table     public.dining_tables;
  v_branch    public.branches;
  v_menu      public.menus;
  v_line      jsonb;
  v_item      public.menu_items;
  v_variant   public.menu_variants;
  v_qty       integer;
  v_price     numeric(12, 2);
  v_subtotal  numeric(12, 2) := 0;
  v_service   numeric(12, 2) := 0;
  v_tax       numeric(12, 2) := 0;
  v_total     numeric(12, 2) := 0;
  v_lines     integer := 0;
  v_units     integer := 0;
  v_items     jsonb := '[]'::jsonb;
  v_name      text;
  v_vname     text;
  v_note      text := nullif(trim(coalesce(p_note, '')), '');
  v_line_note text;
  v_srate     numeric(6, 2);
  v_trate     numeric(6, 2);
  v_key       text;
  v_order     uuid;
  v_ttl       integer;
  v_pending   integer;
begin
  -- الحجم: الطلب كله مش أكبر من 8 كيلوبايت، 40 سطر، 60 وحدة
  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'الطلب فاضي.');
  end if;

  if length(p_items::text) > 8000 then
    return jsonb_build_object('ok', false, 'error', 'الطلب كبير أوي.');
  end if;

  if jsonb_array_length(p_items) = 0 or jsonb_array_length(p_items) > 40 then
    return jsonb_build_object('ok', false, 'error', 'عدد الأصناف في الطلب مش مظبوط.');
  end if;

  if v_note is not null and length(v_note) > 200 then
    return jsonb_build_object('ok', false, 'error', 'الملاحظة طويلة أوي (200 حرف كتير).');
  end if;

  -- الحدود: لكل عنوان، ولكل ترابيزة، ولكل فرع
  if not public.rate_ok('ip:' || v_ip, 'order_submit', 8, 600) then
    return jsonb_build_object('ok', false, 'error', 'بعتنالنا طلبات كتير من الجهاز ده. استنى شوية وجرّب تاني.');
  end if;

  if not public.rate_ok('tok:' || lower(trim(coalesce(p_token, ''))), 'order_submit_token', 6, 600) then
    return jsonb_build_object('ok', false, 'error', 'الترابيزة دي بعتت طلبات كتير. نده الويتر.');
  end if;

  select * into v_table
  from public.dining_tables d
  where d.qr_token = lower(trim(coalesce(p_token, '')));

  if not found or not v_table.is_active then
    return jsonb_build_object('ok', false, 'error', 'الكود ده مش شغال. نده الويتر.');
  end if;

  select * into v_branch from public.branches b where b.id = v_table.branch_id;
  select * into v_menu from public.menus m where m.branch_id = v_branch.id;

  if not found or not v_menu.is_published then
    return jsonb_build_object('ok', false, 'error', 'المنيو مش متاح دلوقتي.');
  end if;

  if not public.rate_ok('br:' || v_branch.id::text, 'order_submit_branch', 40, 3600) then
    return jsonb_build_object('ok', false, 'error', 'الفرع مستلم طلبات كتير دلوقتي. جرّب بعد شوية.');
  end if;

  -- طلب واحد مستني في المرة، وطلبين بالكتير على نفس الترابيزة
  select count(*) into v_pending
  from public.table_orders o
  where o.table_id = v_table.id
    and o.status = 'pending'
    and o.expires_at > now();

  if v_pending >= 2 then
    return jsonb_build_object('ok', false, 'error', 'فيه طلب مستني الرد على الترابيزة دي. استنى الكاشير.');
  end if;

  -- كل سطر بيتحقق من منيو الفرع نفسه، والسعر من عندنا.
  -- النسبة اللي البرنامج رفعها مع الصنف هي اللي بتتحسب، وتعليق العميل بيتخزن مع السطر.
  for v_line in select * from jsonb_array_elements(p_items) loop
    select * into v_item
    from public.menu_items i
    where i.branch_id = v_branch.id
      and i.item_id = trim(coalesce(v_line ->> 'item_id', ''));

    if not found or not v_item.available then
      return jsonb_build_object('ok', false, 'error', 'صنف في الطلب مش متاح دلوقتي. حدّث المنيو وجرّب تاني.');
    end if;

    v_qty := coalesce((v_line ->> 'qty')::integer, 0);
    if v_qty < 1 or v_qty > 20 then
      return jsonb_build_object('ok', false, 'error', 'الكمية مش مظبوطة.');
    end if;

    v_units := v_units + v_qty;
    if v_units > 60 then
      return jsonb_build_object('ok', false, 'error', 'الطلب كبير أوي. اطلب على مرتين.');
    end if;

    v_price := v_item.price;
    v_name := v_item.name;
    v_vname := null;

    if nullif(trim(coalesce(v_line ->> 'variant_id', '')), '') is not null then
      select * into v_variant
      from public.menu_variants v
      where v.branch_id = v_branch.id
        and v.item_id = v_item.item_id
        and v.variant_id = trim(v_line ->> 'variant_id');

      if not found or not v_variant.available then
        return jsonb_build_object('ok', false, 'error', 'الحجم اللي اخترته مش متاح. حدّث المنيو وجرّب تاني.');
      end if;

      v_price := v_variant.price;
      v_vname := v_variant.name;
    end if;

    v_line_note := nullif(left(trim(coalesce(v_line ->> 'note', '')), 120), '');
    v_srate := coalesce(v_item.service_rate, 0);
    v_trate := coalesce(v_item.tax_rate, 0);

    v_subtotal := v_subtotal + (v_price * v_qty);
    v_service := v_service + round(v_price * v_qty * v_srate / 100, 2);
    v_tax := v_tax + round(v_price * v_qty * v_trate / 100, 2);
    v_lines := v_lines + 1;

    v_items := v_items || jsonb_build_array(jsonb_build_object(
      'item_id', v_item.item_id,
      'variant_id', v_variant.variant_id,
      'name', v_name,
      'variant_name', v_vname,
      'qty', v_qty,
      'price', v_price,
      'line_total', v_price * v_qty,
      'note', v_line_note,
      'service_rate', v_srate,
      'tax_rate', v_trate
    ));
  end loop;

  if v_lines = 0 then
    return jsonb_build_object('ok', false, 'error', 'الطلب فاضي.');
  end if;

  v_total := v_subtotal + v_service + v_tax;

  -- لو العميل شاف إجمالي مختلف، بنوقفه ونوريه الأسعار الجديدة
  if p_expected_total is not null and abs(v_total - p_expected_total) > 0.01 then
    return jsonb_build_object(
      'ok', false,
      'price_changed', true,
      'total', v_total,
      'service_amount', v_service,
      'tax_amount', v_tax,
      'error', 'الأسعار اتغيّرت. راجع الطلب وجرّب تاني.'
    );
  end if;

  v_key := replace(replace(gen_random_uuid()::text, '-', ''), '-', '')
           || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  v_ttl := greatest(60, coalesce(v_branch.table_order_ttl_seconds, 300));

  insert into public.table_orders (
    branch_id, table_id, client_key, items, lines_count, units_count,
    total, service_amount, tax_amount, currency, note, ip_hash, expires_at
  )
  values (
    v_branch.id, v_table.id, v_key, v_items, v_lines, v_units,
    v_total, v_service, v_tax, v_menu.currency, v_note,
    encode(extensions.digest(coalesce(v_ip, 'unknown'), 'sha256'), 'hex'),
    now() + make_interval(secs => v_ttl)
  )
  returning id into v_order;

  return jsonb_build_object(
    'ok', true,
    'order_id', v_order,
    'client_key', v_key,
    'total', v_total,
    'service_amount', v_service,
    'tax_amount', v_tax,
    'currency', v_menu.currency,
    'expires_at', now() + make_interval(secs => v_ttl),
    'table_label', v_table.label
  );
end;
$function$;

-- حارس: نسخة واحدة بس من public.table_order_status بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'table_order_status'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.table_order_status(p_order_id uuid, p_client_key text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_ip    text := public.request_ip();
  v_order public.table_orders;
begin
  if not public.rate_ok('ip:' || v_ip, 'order_status', 120, 60) then
    return jsonb_build_object('ok', false, 'error', 'محاولات كتير.');
  end if;

  update public.table_orders o
     set status = 'expired', decided_at = now()
   where o.id = p_order_id
     and o.status = 'pending'
     and o.expires_at < now();

  select * into v_order
  from public.table_orders o
  where o.id = p_order_id
    and o.client_key = coalesce(p_client_key, '');

  if not found then
    return jsonb_build_object('ok', false);
  end if;

  return jsonb_build_object(
    'ok', true,
    'status', v_order.status,
    'total', v_order.total,
    'service_amount', coalesce(v_order.service_amount, 0),
    'tax_amount', coalesce(v_order.tax_amount, 0),
    'table_open', coalesce(v_order.table_open, false),
    'currency', v_order.currency,
    'app_order_no', v_order.app_order_no,
    'refuse_code', v_order.refuse_code,
    'refuse_note', v_order.refuse_note,
    'created_at', v_order.created_at,
    'expires_at', v_order.expires_at,
    'decided_at', v_order.decided_at
  );
end;
$function$;

-- ----------------------------------------------------------------------------
-- 6) تنظيف الطلبات القديمة (بيتنادى من المجدول)
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.purge_table_orders بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'purge_table_orders'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.purge_table_orders()
 returns integer
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_deleted integer;
begin
  with gone as (
    delete from public.table_orders o
    where (o.status in ('accepted', 'refused', 'expired') and o.decided_at < now() - interval '30 days')
       or (o.status = 'pending' and o.created_at < now() - interval '2 days')
    returning 1
  )
  select count(*) into v_deleted from gone;

  delete from public.public_requests where at < now() - interval '1 day';

  return v_deleted;
end;
$function$;

-- ----------------------------------------------------------------------------
-- 7) إدارة الطاولات من لوحة المالك
--    create_dining_table بتعمل توكن مرة واحدة، وregenerate_table_token هي
--    الاستثناء الوحيد اللي بيغيّر توكن — للطاولة اللي كودها اتحرق، وبيتنادى
--    بقرار من صاحب المحل، مش من حاله.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.list_dining_tables بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'list_dining_tables'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.list_dining_tables()
 returns jsonb
 language plpgsql
 stable
 security definer
 set search_path to ''
as $function$
declare
  v_uid  uuid := auth.uid();
  v_rows jsonb;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;

  select coalesce(jsonb_agg(row_to_json(t) order by t.branch_name, t.label), '[]'::jsonb)
  into v_rows
  from (
    select d.id, d.branch_id, b.name as branch_name, d.label, d.qr_token, d.is_active,
           public.table_url(d.qr_token) as table_url,
           d.created_at
    from public.dining_tables d
    join public.branches b on b.id = d.branch_id
    where d.branch_id in (select public.current_owner_branch_ids())
  ) t;

  return v_rows;
end;
$function$;

-- حارس: نسخة واحدة بس من public.create_dining_table بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'create_dining_table'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.create_dining_table(p_branch_id uuid, p_label text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_uid   uuid := auth.uid();
  v_label text := trim(coalesce(p_label, ''));
  v_token text;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;

  if not exists (
    select 1 from public.branches b
    where b.id = p_branch_id and b.id in (select public.current_owner_branch_ids())
  ) then
    raise exception 'الفرع ده مش بتاعك' using errcode = '42501';
  end if;

  if v_label = '' or length(v_label) > 40 then
    raise exception 'اسم الترابيزة مطلوب (40 حرف كتير)';
  end if;

  if exists (select 1 from public.dining_tables d where d.branch_id = p_branch_id and d.label = v_label) then
    raise exception 'فيه ترابيزة بنفس الاسم في الفرع ده';
  end if;

  loop
    v_token := public.new_table_token();
    exit when not exists (select 1 from public.dining_tables d where d.qr_token = v_token);
  end loop;

  insert into public.dining_tables (branch_id, label, qr_token)
  values (p_branch_id, v_label, v_token);

  return jsonb_build_object('ok', true, 'label', v_label, 'qr_token', v_token,
                            'table_url', public.table_url(v_token));
end;
$function$;

-- حارس: نسخة واحدة بس من public.set_dining_table_active بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','boolean'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'set_dining_table_active'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.set_dining_table_active(p_table_id uuid, p_active boolean)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;

  if not exists (
    select 1 from public.dining_tables d
    where d.id = p_table_id and d.branch_id in (select public.current_owner_branch_ids())
  ) then
    raise exception 'الترابيزة دي مش بتاعتك' using errcode = '42501';
  end if;

  update public.dining_tables set is_active = coalesce(p_active, false) where id = p_table_id;
  return jsonb_build_object('ok', true, 'is_active', coalesce(p_active, false));
end;
$function$;

-- حارس: نسخة واحدة بس من public.regenerate_table_token بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'regenerate_table_token'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.regenerate_table_token(p_table_id uuid)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_uid   uuid := auth.uid();
  v_token text;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;

  if not exists (
    select 1 from public.dining_tables d
    where d.id = p_table_id and d.branch_id in (select public.current_owner_branch_ids())
  ) then
    raise exception 'الترابيزة دي مش بتاعتك' using errcode = '42501';
  end if;

  loop
    v_token := public.new_table_token();
    exit when not exists (select 1 from public.dining_tables d where d.qr_token = v_token);
  end loop;

  update public.dining_tables set qr_token = v_token where id = p_table_id;

  return jsonb_build_object('ok', true, 'qr_token', v_token, 'table_url', public.table_url(v_token));
end;
$function$;

revoke all on function public.public_table(text) from public;
revoke all on function public.submit_table_order(text, jsonb, text, numeric) from public;
revoke all on function public.table_order_status(uuid, text) from public;
revoke all on function public.list_dining_tables() from public;
revoke all on function public.create_dining_table(uuid, text) from public;
revoke all on function public.set_dining_table_active(uuid, boolean) from public;
revoke all on function public.regenerate_table_token(uuid) from public;
revoke all on function public.purge_table_orders() from public;

grant execute on function public.public_table(text) to anon, authenticated, service_role;
grant execute on function public.submit_table_order(text, jsonb, text, numeric) to anon, authenticated, service_role;
grant execute on function public.table_order_status(uuid, text) to anon, authenticated, service_role;
grant execute on function public.list_dining_tables() to anon, authenticated, service_role;
grant execute on function public.create_dining_table(uuid, text) to anon, authenticated, service_role;
grant execute on function public.set_dining_table_active(uuid, boolean) to anon, authenticated, service_role;
grant execute on function public.regenerate_table_token(uuid) to anon, authenticated, service_role;
grant execute on function public.purge_table_orders() to service_role;

commit;



-- ============================================================================
-- [11/36] egsoft-dashboard-table-order-comments-charges.sql
-- تعليق على كل سطر، والخدمة والضريبة، وعلامة الطاولة المشغولة
-- ============================================================================

-- ============================================================
-- Per-item comments, and service and tax, on the table order page.
--
-- The table QR feature (egsoft-dashboard-table-qr.sql) puts the order on the
-- board. This file is what the customer page and the cashier app need on top:
--
--  * menu_items.service_rate / tax_rate - the rate that applies to each item
--    for dine-in. The app works it out from the restaurant charge rules and
--    pushes it with the menu, because the rules live in the shop's own
--    database, not here.
--  * table_orders.service_amount / tax_amount - what was added to the total.
--  * table_orders.table_open - the table already had an open order in the
--    till, so a refusal is "the addition was refused, your order is
--    untouched", not "the order was cancelled".
--  * submit_table_order stores a comment per line and adds service and tax to
--    the total it returns; the expected total the page sends is the same
--    total, so a price change is still caught.
--  * claim_next_table_order hands the lines and their comments to the till.
--  * decide_table_order takes p_table_open and records it.
--  * table_order_status returns the amounts and the flag.
--
-- Safe to run more than once. Run it after egsoft-dashboard-table-qr.sql.
-- ============================================================

-- النسب المرفوعة مع المنيو، ومبالغ الخدمة والضريبة على طلب الطاولة،
-- وعلامة «الطاولة كان عليها أوردر» اللي بتحدد صيغة الرفض للعميل.
alter table public.menu_items add column if not exists service_rate numeric(6,2) not null default 0;
alter table public.menu_items add column if not exists tax_rate numeric(6,2) not null default 0;
alter table public.table_orders add column if not exists service_amount numeric(12,2) not null default 0;
alter table public.table_orders add column if not exists tax_amount numeric(12,2) not null default 0;
alter table public.table_orders add column if not exists table_open boolean;

-- حارس: نسخة واحدة بس من public.table_menu بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'table_menu'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.table_menu(p_branch_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object(
           'name', c.name,
           'description', c.description,
           'available', c.available,
           'items', coalesce((
             select jsonb_agg(jsonb_build_object(
                      'id', i.item_id,
                      'name', i.name,
                      'description', i.description,
                      'price', i.price,
                      'available', i.available,
                      'image_url', i.image_url,
                      'service_rate', coalesce(i.service_rate, 0),
                      'tax_rate', coalesce(i.tax_rate, 0),
                      'variants', coalesce((
                        select jsonb_agg(jsonb_build_object(
                                 'id', v.variant_id,
                                 'name', v.name,
                                 'price', v.price,
                                 'available', v.available
                               ) order by v.sort, v.name)
                        from public.menu_variants v
                        where v.branch_id = i.branch_id and v.item_id = i.item_id
                      ), '[]'::jsonb)
                    ) order by i.sort, i.name)
             from public.menu_items i
             where i.branch_id = c.branch_id and i.category_id = c.category_id
           ), '[]'::jsonb)
         ) order by c.sort, c.name), '[]'::jsonb)
  from public.menu_categories c
  where c.branch_id = p_branch_id
$function$;

-- حارس: نسخة واحدة بس من public.push_menu بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','jsonb','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'push_menu'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.push_menu(p_branch_id uuid, p_ingest_key text, p_menu jsonb, p_machine_id text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch   public.branches;
  v_menu     jsonb := coalesce(p_menu, '{}'::jsonb);
  v_cur      text;
  v_src      timestamptz;
  v_revision bigint;
  v_cats     jsonb := case when jsonb_typeof(v_menu -> 'categories') = 'array' then v_menu -> 'categories' else '[]'::jsonb end;
  v_items    integer := 0;
  v_existing public.menus;
begin
  if p_branch_id is null or coalesce(p_ingest_key, '') = '' then
    raise exception 'branch_id و ingest_key مطلوبين';
  end if;

  select * into v_branch from public.branches b where b.id = p_branch_id and b.ingest_key = p_ingest_key;
  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  v_cur := upper(coalesce(nullif(v_menu ->> 'currency', ''), v_branch.currency));
  if v_cur <> v_branch.currency then
    raise exception 'العملة المرسلة (%) مش عملة الفرع (%)', v_cur, v_branch.currency;
  end if;

  v_src := nullif(v_menu ->> 'updated_at', '')::timestamptz;

  select * into v_existing from public.menus m where m.branch_id = v_branch.id;

  -- نسخة أقدم من اللي عندنا؟ بنتجاهلها بدل ما نرجّع المنيو لورا
  if found and v_src is not null and v_existing.source_updated_at is not null
     and v_src < v_existing.source_updated_at then
    return jsonb_build_object(
      'ok', true,
      'ignored', true,
      'reason', 'out_of_order',
      'revision', v_existing.menu_revision
    );
  end if;

  delete from public.menu_variants where branch_id = v_branch.id;
  delete from public.menu_items where branch_id = v_branch.id;
  delete from public.menu_categories where branch_id = v_branch.id;

  insert into public.menu_categories (branch_id, category_id, name, description, sort, available)
  select v_branch.id,
         coalesce(nullif(c ->> 'id', ''), md5(c::text)),
         coalesce(nullif(c ->> 'name', ''), 'قسم'),
         nullif(c ->> 'description', ''),
         coalesce(nullif(c ->> 'sort', '')::integer, 0),
         coalesce((c ->> 'available')::boolean, true)
  from jsonb_array_elements(v_cats) c
  on conflict (branch_id, category_id) do nothing;

  -- النسبة المرفوعة مع الصنف هي نسبة الخدمة/الضريبة اللي بتتطبق عليه في الصالة،
  -- محسوبة في البرنامج من قواعد المطعم. لو مش مرفوعة، صفر.
  insert into public.menu_items (branch_id, category_id, item_id, name, description, price, available, sort, image_url, service_rate, tax_rate)
  select v_branch.id,
         coalesce(nullif(c ->> 'id', ''), md5(c::text)),
         coalesce(nullif(i ->> 'id', ''), md5(i::text)),
         coalesce(nullif(i ->> 'name', ''), 'صنف'),
         nullif(i ->> 'description', ''),
         coalesce(nullif(i ->> 'price', '')::numeric, 0),
         coalesce((i ->> 'available')::boolean, true),
         coalesce(nullif(i ->> 'sort', '')::integer, 0),
         nullif(i ->> 'image_url', ''),
         coalesce(nullif(i ->> 'service_rate', '')::numeric, 0),
         coalesce(nullif(i ->> 'tax_rate', '')::numeric, 0)
  from jsonb_array_elements(v_cats) c
  cross join lateral jsonb_array_elements(case when jsonb_typeof(c -> 'items') = 'array' then c -> 'items' else '[]'::jsonb end) i
  on conflict (branch_id, item_id) do update set
    category_id  = excluded.category_id,
    name         = excluded.name,
    description  = excluded.description,
    price        = excluded.price,
    available    = excluded.available,
    sort         = excluded.sort,
    image_url    = excluded.image_url,
    service_rate = excluded.service_rate,
    tax_rate     = excluded.tax_rate;

  insert into public.menu_variants (branch_id, item_id, variant_id, name, price, sort, available)
  select v_branch.id,
         coalesce(nullif(i ->> 'id', ''), md5(i::text)),
         coalesce(nullif(v ->> 'id', ''), md5(v::text)),
         coalesce(nullif(v ->> 'name', ''), 'حجم'),
         coalesce(nullif(v ->> 'price', '')::numeric, 0),
         coalesce(nullif(v ->> 'sort', '')::integer, 0),
         coalesce((v ->> 'available')::boolean, true)
  from jsonb_array_elements(v_cats) c
  cross join lateral jsonb_array_elements(case when jsonb_typeof(c -> 'items') = 'array' then c -> 'items' else '[]'::jsonb end) i
  cross join lateral jsonb_array_elements(case when jsonb_typeof(i -> 'variants') = 'array' then i -> 'variants' else '[]'::jsonb end) v
  on conflict (branch_id, item_id, variant_id) do update set
    name      = excluded.name,
    price     = excluded.price,
    sort      = excluded.sort,
    available = excluded.available;

  select count(*) into v_items from public.menu_items mi where mi.branch_id = v_branch.id;

  insert into public.menus (branch_id, shop_id, menu_revision, currency, is_published, note, source_updated_at, received_at)
  values (v_branch.id, v_branch.shop_id, 1, v_cur, coalesce((v_menu ->> 'published')::boolean, true), nullif(v_menu ->> 'note', ''), v_src, now())
  on conflict (branch_id) do update set
    menu_revision     = public.menus.menu_revision + 1,
    currency          = excluded.currency,
    is_published      = excluded.is_published,
    note              = excluded.note,
    source_updated_at = coalesce(excluded.source_updated_at, public.menus.source_updated_at),
    received_at       = now()
  returning menu_revision into v_revision;

  return jsonb_build_object(
    'ok', true,
    'ignored', false,
    'revision', v_revision,
    'items_count', v_items,
    'received_at', now()
  );
end;
$function$;

-- حارس: نسخة واحدة بس من public.submit_table_order بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','jsonb','text','numeric'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'submit_table_order'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.submit_table_order(p_token text, p_items jsonb, p_note text DEFAULT NULL::text, p_expected_total numeric DEFAULT NULL::numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_ip        text := public.request_ip();
  v_table     public.dining_tables;
  v_branch    public.branches;
  v_menu      public.menus;
  v_line      jsonb;
  v_item      public.menu_items;
  v_variant   public.menu_variants;
  v_qty       integer;
  v_price     numeric(12, 2);
  v_subtotal  numeric(12, 2) := 0;
  v_service   numeric(12, 2) := 0;
  v_tax       numeric(12, 2) := 0;
  v_total     numeric(12, 2) := 0;
  v_lines     integer := 0;
  v_units     integer := 0;
  v_items     jsonb := '[]'::jsonb;
  v_name      text;
  v_vname     text;
  v_note      text := nullif(trim(coalesce(p_note, '')), '');
  v_line_note text;
  v_srate     numeric(6, 2);
  v_trate     numeric(6, 2);
  v_key       text;
  v_order     uuid;
  v_ttl       integer;
  v_pending   integer;
begin
  -- الحجم: الطلب كله مش أكبر من 8 كيلوبايت، 40 سطر، 60 وحدة
  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'الطلب فاضي.');
  end if;

  if length(p_items::text) > 8000 then
    return jsonb_build_object('ok', false, 'error', 'الطلب كبير أوي.');
  end if;

  if jsonb_array_length(p_items) = 0 or jsonb_array_length(p_items) > 40 then
    return jsonb_build_object('ok', false, 'error', 'عدد الأصناف في الطلب مش مظبوط.');
  end if;

  if v_note is not null and length(v_note) > 200 then
    return jsonb_build_object('ok', false, 'error', 'الملاحظة طويلة أوي (200 حرف كتير).');
  end if;

  -- الحدود: لكل عنوان، ولكل ترابيزة، ولكل فرع
  if not public.rate_ok('ip:' || v_ip, 'order_submit', 8, 600) then
    return jsonb_build_object('ok', false, 'error', 'بعتنالنا طلبات كتير من الجهاز ده. استنى شوية وجرّب تاني.');
  end if;

  if not public.rate_ok('tok:' || lower(trim(coalesce(p_token, ''))), 'order_submit_token', 6, 600) then
    return jsonb_build_object('ok', false, 'error', 'الترابيزة دي بعتت طلبات كتير. نده الويتر.');
  end if;

  select * into v_table
  from public.dining_tables d
  where d.qr_token = lower(trim(coalesce(p_token, '')));

  if not found or not v_table.is_active then
    return jsonb_build_object('ok', false, 'error', 'الكود ده مش شغال. نده الويتر.');
  end if;

  select * into v_branch from public.branches b where b.id = v_table.branch_id;
  select * into v_menu from public.menus m where m.branch_id = v_branch.id;

  if not found or not v_menu.is_published then
    return jsonb_build_object('ok', false, 'error', 'المنيو مش متاح دلوقتي.');
  end if;

  if not public.rate_ok('br:' || v_branch.id::text, 'order_submit_branch', 40, 3600) then
    return jsonb_build_object('ok', false, 'error', 'الفرع مستلم طلبات كتير دلوقتي. جرّب بعد شوية.');
  end if;

  -- طلب واحد مستني في المرة، وطلبين بالكتير على نفس الترابيزة
  select count(*) into v_pending
  from public.table_orders o
  where o.table_id = v_table.id
    and o.status = 'pending'
    and o.expires_at > now();

  if v_pending >= 2 then
    return jsonb_build_object('ok', false, 'error', 'فيه طلب مستني الرد على الترابيزة دي. استنى الكاشير.');
  end if;

  -- كل سطر بيتحقق من منيو الفرع نفسه، والسعر من عندنا.
  -- النسبة اللي البرنامج رفعها مع الصنف هي اللي بتتحسب، وتعليق العميل بيتخزن مع السطر.
  for v_line in select * from jsonb_array_elements(p_items) loop
    select * into v_item
    from public.menu_items i
    where i.branch_id = v_branch.id
      and i.item_id = trim(coalesce(v_line ->> 'item_id', ''));

    if not found or not v_item.available then
      return jsonb_build_object('ok', false, 'error', 'صنف في الطلب مش متاح دلوقتي. حدّث المنيو وجرّب تاني.');
    end if;

    v_qty := coalesce((v_line ->> 'qty')::integer, 0);
    if v_qty < 1 or v_qty > 20 then
      return jsonb_build_object('ok', false, 'error', 'الكمية مش مظبوطة.');
    end if;

    v_units := v_units + v_qty;
    if v_units > 60 then
      return jsonb_build_object('ok', false, 'error', 'الطلب كبير أوي. اطلب على مرتين.');
    end if;

    v_price := v_item.price;
    v_name := v_item.name;
    v_vname := null;

    if nullif(trim(coalesce(v_line ->> 'variant_id', '')), '') is not null then
      select * into v_variant
      from public.menu_variants v
      where v.branch_id = v_branch.id
        and v.item_id = v_item.item_id
        and v.variant_id = trim(v_line ->> 'variant_id');

      if not found or not v_variant.available then
        return jsonb_build_object('ok', false, 'error', 'الحجم اللي اخترته مش متاح. حدّث المنيو وجرّب تاني.');
      end if;

      v_price := v_variant.price;
      v_vname := v_variant.name;
    end if;

    v_line_note := nullif(left(trim(coalesce(v_line ->> 'note', '')), 120), '');
    v_srate := coalesce(v_item.service_rate, 0);
    v_trate := coalesce(v_item.tax_rate, 0);

    v_subtotal := v_subtotal + (v_price * v_qty);
    v_service := v_service + round(v_price * v_qty * v_srate / 100, 2);
    v_tax := v_tax + round(v_price * v_qty * v_trate / 100, 2);
    v_lines := v_lines + 1;

    v_items := v_items || jsonb_build_array(jsonb_build_object(
      'item_id', v_item.item_id,
      'variant_id', v_variant.variant_id,
      'name', v_name,
      'variant_name', v_vname,
      'qty', v_qty,
      'price', v_price,
      'line_total', v_price * v_qty,
      'note', v_line_note,
      'service_rate', v_srate,
      'tax_rate', v_trate
    ));
  end loop;

  if v_lines = 0 then
    return jsonb_build_object('ok', false, 'error', 'الطلب فاضي.');
  end if;

  v_total := v_subtotal + v_service + v_tax;

  -- لو العميل شاف إجمالي مختلف، بنوقفه ونوريه الأسعار الجديدة
  if p_expected_total is not null and abs(v_total - p_expected_total) > 0.01 then
    return jsonb_build_object(
      'ok', false,
      'price_changed', true,
      'total', v_total,
      'service_amount', v_service,
      'tax_amount', v_tax,
      'error', 'الأسعار اتغيّرت. راجع الطلب وجرّب تاني.'
    );
  end if;

  v_key := replace(replace(gen_random_uuid()::text, '-', ''), '-', '')
           || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  v_ttl := greatest(60, coalesce(v_branch.table_order_ttl_seconds, 300));

  insert into public.table_orders (
    branch_id, table_id, client_key, items, lines_count, units_count,
    total, service_amount, tax_amount, currency, note, ip_hash, expires_at
  )
  values (
    v_branch.id, v_table.id, v_key, v_items, v_lines, v_units,
    v_total, v_service, v_tax, v_menu.currency, v_note,
    encode(extensions.digest(coalesce(v_ip, 'unknown'), 'sha256'), 'hex'),
    now() + make_interval(secs => v_ttl)
  )
  returning id into v_order;

  return jsonb_build_object(
    'ok', true,
    'order_id', v_order,
    'client_key', v_key,
    'total', v_total,
    'service_amount', v_service,
    'tax_amount', v_tax,
    'currency', v_menu.currency,
    'expires_at', now() + make_interval(secs => v_ttl),
    'table_label', v_table.label
  );
end;
$function$;

-- حارس: نسخة واحدة بس من public.claim_next_table_order بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'claim_next_table_order'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.claim_next_table_order(p_branch_id uuid, p_ingest_key text, p_device_id text DEFAULT NULL::text, p_machine_id text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch  public.branches;
  v_order   public.table_orders;
  v_table   public.dining_tables;
  v_pending integer;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  -- الطلبات اللي فات وقتها بتتقفل لوحدها
  update public.table_orders o
     set status = 'expired', decided_at = now()
   where o.branch_id = v_branch.id
     and o.status = 'pending'
     and o.expires_at < now();

  select * into v_order
  from public.table_orders o
  where o.branch_id = v_branch.id
    and o.status = 'pending'
    and o.expires_at > now()
    and (o.claimed_at is null or o.claimed_at < now() - interval '90 seconds')
  order by o.created_at
  limit 1
  for update skip locked;

  if not found then
    select count(*) into v_pending
    from public.table_orders o
    where o.branch_id = v_branch.id and o.status = 'pending' and o.expires_at > now();

    return jsonb_build_object('ok', true, 'order', null, 'pending_count', coalesce(v_pending, 0));
  end if;

  update public.table_orders
     set claimed_at = now(), claimed_by = nullif(trim(coalesce(p_device_id, '')), '')
   where id = v_order.id;

  select * into v_table from public.dining_tables d where d.id = v_order.table_id;

  select count(*) into v_pending
  from public.table_orders o
  where o.branch_id = v_branch.id and o.status = 'pending' and o.expires_at > now();

  return jsonb_build_object(
    'ok', true,
    'pending_count', coalesce(v_pending, 0),
    'order', jsonb_build_object(
      'id', v_order.id,
      'table_label', v_table.label,
      'items', v_order.items,
      'lines_count', v_order.lines_count,
      'units_count', v_order.units_count,
      'total', v_order.total,
      'service_amount', coalesce(v_order.service_amount, 0),
      'tax_amount', coalesce(v_order.tax_amount, 0),
      'currency', v_order.currency,
      'note', v_order.note,
      'created_at', v_order.created_at,
      'expires_at', v_order.expires_at
    )
  );
end;
$function$;

-- p_table_open: الطاولة كان عليها أوردر مفتوح في الكاشير قبل الطلب ده.
-- بيتخزن مع القرار عشان صفحة العميل تعرف تقول «الإضافة مرفوضة وطلبك الأصلي زي ما هو»
-- بدل «تم إلغاء الأوردر» لما يكون ده أول طلب على الطاولة.
drop function if exists public.decide_table_order(uuid, text, uuid, boolean, text, text, text, text);

-- حارس: نسخة واحدة بس من public.decide_table_order بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','uuid','boolean','text','text','text','text','boolean'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'decide_table_order'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.decide_table_order(p_branch_id uuid, p_ingest_key text, p_order_id uuid, p_accept boolean, p_app_order_no text DEFAULT NULL::text, p_refuse_code text DEFAULT NULL::text, p_refuse_reason text DEFAULT NULL::text, p_machine_id text DEFAULT NULL::text, p_table_open boolean DEFAULT NULL::boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch public.branches;
  v_order  public.table_orders;
  v_code   text := lower(trim(coalesce(p_refuse_code, 'other')));
  v_note   text := nullif(left(trim(coalesce(p_refuse_reason, '')), 200), '');
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  select * into v_order
  from public.table_orders o
  where o.id = p_order_id and o.branch_id = v_branch.id
  for update;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'الطلب مش موجود.');
  end if;

  if v_order.status <> 'pending' then
    return jsonb_build_object('ok', false, 'error', 'الطلب ده اتقرر خلاص.', 'status', v_order.status);
  end if;

  if v_order.expires_at < now() then
    update public.table_orders set status = 'expired', decided_at = now() where id = v_order.id;
    return jsonb_build_object('ok', false, 'error', 'وقت الطلب فات.', 'status', 'expired');
  end if;

  if p_accept then
    -- القبول من غير رقم أوردر من التطبيق مش قبول
    if nullif(trim(coalesce(p_app_order_no, '')), '') is null then
      return jsonb_build_object('ok', false, 'error', 'رقم الأوردر في التطبيق مطلوب مع القبول.');
    end if;

    update public.table_orders
       set status = 'accepted',
           app_order_no = trim(p_app_order_no),
           table_open = coalesce(p_table_open, table_open),
           decided_at = now()
     where id = v_order.id;

    return jsonb_build_object('ok', true, 'status', 'accepted', 'app_order_no', trim(p_app_order_no));
  end if;

  -- الرفض بكود من خمسة بس. النص اللي العميل بيشوفه مكتوب في صفحة الطلب نفسها
  -- ومربوط بالكود، عشان الكلام اللي بيوصله يبقى واحد دايمًا.
  -- سبب الكاشير الحر بيتخزن للمراجعة، ومش بيتبعت للعميل.
  v_code := case v_code
              when 'sold_out'   then 'sold_out'
              when 'table_busy' then 'table_busy'
              when 'closed'     then 'closed'
              when 'duplicate'  then 'duplicate'
              else 'other'
            end;

  update public.table_orders
     set status = 'refused',
         refuse_code = v_code,
         refuse_note = v_note,
         table_open = coalesce(p_table_open, table_open),
         decided_at = now()
   where id = v_order.id;

  return jsonb_build_object('ok', true, 'status', 'refused', 'refuse_code', v_code);
end;
$function$;

grant execute on function public.decide_table_order(uuid, text, uuid, boolean, text, text, text, text, boolean) to anon, authenticated, service_role;

-- حارس: نسخة واحدة بس من public.table_order_status بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'table_order_status'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.table_order_status(p_order_id uuid, p_client_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_ip    text := public.request_ip();
  v_order public.table_orders;
begin
  if not public.rate_ok('ip:' || v_ip, 'order_status', 120, 60) then
    return jsonb_build_object('ok', false, 'error', 'محاولات كتير.');
  end if;

  update public.table_orders o
     set status = 'expired', decided_at = now()
   where o.id = p_order_id
     and o.status = 'pending'
     and o.expires_at < now();

  select * into v_order
  from public.table_orders o
  where o.id = p_order_id
    and o.client_key = coalesce(p_client_key, '');

  if not found then
    return jsonb_build_object('ok', false);
  end if;

  return jsonb_build_object(
    'ok', true,
    'status', v_order.status,
    'total', v_order.total,
    'service_amount', coalesce(v_order.service_amount, 0),
    'tax_amount', coalesce(v_order.tax_amount, 0),
    'table_open', coalesce(v_order.table_open, false),
    'currency', v_order.currency,
    'app_order_no', v_order.app_order_no,
    'refuse_code', v_order.refuse_code,
    'refuse_note', v_order.refuse_note,
    'created_at', v_order.created_at,
    'expires_at', v_order.expires_at,
    'decided_at', v_order.decided_at
  );
end;
$function$;



-- ============================================================================
-- [12/36] egsoft-dashboard-menu-push.sql
-- نشر المنيو: branches.menu_slug، push_menu، صفحة المنيو العامة
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — نشر المنيو على الموقع
-- ملف تكميلي. اتعمل بعد egsoft-dashboard-table-ordering.sql، لأن جداول المنيو
-- اللي بيقراها ويكتبها موجودة هناك.
-- آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) branches.menu_slug: عنوان صفحة منيو الفرع على الموقع
--   2) new_menu_slug وmenu_url: توليد العنوان ورابط الصفحة
--   3) ensure_menu_slug: عنوان ثابت للفرع، بيتولّد مرة واحدة ويفضل زي ما هو
--   4) push_menu: التطبيق بيرفع المنيو كله، والدالة بتستبدله وتحسب النسخة
--   5) public_request_allowed: حد المحاولات لصفحة المنيو
--   6) public_menu وpublic_menu_revision: الصفحة العامة والنسخة اللي بتتغير
--   7) regenerate_menu_slug: صاحب المحل يغيّر عنوان المنيو بقراره
--
-- القواعد اللي الملف ده موجود عشانها:
--   • منيو أقدم من اللي عندنا بيتجاهل، مش بيرجّع المنيو لورا (out_of_order).
--   • العملة اللي جاية مع المنيو لازم تكون عملة الفرع، وإلا الرفع بيترفض.
--   • كل رفع بيستبدل منيو الفرع بالكامل، عشان مايفضلش صنف قديم منسي.
--   • عنوان المنيو (menu_slug) بيتولّد مرة واحدة ويفضل زي ما هو: الرابط ده
--     بيتطبع على أكواد وبيتبعت للناس، فتغييره بيكسر كل حاجة اتوزعت.
--     regenerate_menu_slug موجودة للفرع اللي رابطه اتحرق، وبتتنادى بقرار
--     صاحب المحل، مش من حالها.
--   • سعر الصنف ونسب الخدمة والضريبة بتيجي مع الصنف من التطبيق، لأن القواعد
--     في قاعدة المحل نفسه مش هنا.
--
-- اتنقل من المشروع الشغال يوم 2026-12-28. أي تغيير هنا لازم يتنفّذ على المشروع
-- كمان، والعكس.
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- 1) عنوان المنيو على الفرع
-- ----------------------------------------------------------------------------
alter table public.branches add column if not exists menu_slug text;

comment on column public.branches.menu_slug is
  'عنوان صفحة منيو الفرع على الموقع. بيتولّد مرة واحدة ومابيتغيّرش إلا بقرار صاحب المحل.';

-- ----------------------------------------------------------------------------
-- 2) العنوان والرابط
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.new_menu_slug بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'new_menu_slug'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.new_menu_slug()
 returns text
 language plpgsql
as $function$
declare
  alphabet text := '23456789abcdefghjkmnpqrstuvwxyz';
  out_code text := '';
  i integer;
begin
  for i in 1..8 loop
    out_code := out_code || substr(alphabet, 1 + floor(random() * length(alphabet))::int, 1);
  end loop;
  return out_code;
end;
$function$;

-- حارس: نسخة واحدة بس من public.menu_url بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'menu_url'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.menu_url(p_slug text)
 returns text
 language sql
 stable
 security definer
 set search_path to ''
as $function$
  select rtrim((select s.value from public.app_settings s where s.key = 'public_site_url'), '/')
         || '/#/menu/' || coalesce(p_slug, '')
$function$;

revoke all on function public.new_menu_slug() from public, anon, authenticated;
revoke all on function public.menu_url(text) from public, anon, authenticated;
grant execute on function public.new_menu_slug() to service_role;
grant execute on function public.menu_url(text) to service_role;

-- ----------------------------------------------------------------------------
-- 3) عنوان ثابت للفرع
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.ensure_menu_slug بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'ensure_menu_slug'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.ensure_menu_slug(p_branch_id uuid)
 returns text
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_slug text;
  v_try  text;
begin
  select b.menu_slug into v_slug from public.branches b where b.id = p_branch_id;
  if v_slug is not null then
    return v_slug;
  end if;

  loop
    v_try := public.new_menu_slug();
    exit when not exists (select 1 from public.branches b where b.menu_slug = v_try);
  end loop;

  update public.branches set menu_slug = v_try where id = p_branch_id and menu_slug is null;
  select b.menu_slug into v_slug from public.branches b where b.id = p_branch_id;
  return v_slug;
end;
$function$;

revoke all on function public.ensure_menu_slug(uuid) from public, anon, authenticated;
grant execute on function public.ensure_menu_slug(uuid) to service_role;

-- ----------------------------------------------------------------------------
-- 4) رفع المنيو من التطبيق
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.push_menu بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','jsonb','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'push_menu'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.push_menu(p_branch_id uuid, p_ingest_key text, p_menu jsonb, p_machine_id text default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_branch   public.branches;
  v_menu     jsonb := coalesce(p_menu, '{}'::jsonb);
  v_cur      text;
  v_src      timestamptz;
  v_revision bigint;
  v_cats     jsonb := case when jsonb_typeof(v_menu -> 'categories') = 'array' then v_menu -> 'categories' else '[]'::jsonb end;
  v_items    integer := 0;
  v_existing public.menus;
begin
  if p_branch_id is null or coalesce(p_ingest_key, '') = '' then
    raise exception 'branch_id و ingest_key مطلوبين';
  end if;

  select * into v_branch from public.branches b where b.id = p_branch_id and b.ingest_key = p_ingest_key;
  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  v_cur := upper(coalesce(nullif(v_menu ->> 'currency', ''), v_branch.currency));
  if v_cur <> v_branch.currency then
    raise exception 'العملة المرسلة (%) مش عملة الفرع (%)', v_cur, v_branch.currency;
  end if;

  v_src := nullif(v_menu ->> 'updated_at', '')::timestamptz;

  select * into v_existing from public.menus m where m.branch_id = v_branch.id;

  -- نسخة أقدم من اللي عندنا؟ بنتجاهلها بدل ما نرجّع المنيو لورا
  if found and v_src is not null and v_existing.source_updated_at is not null
     and v_src < v_existing.source_updated_at then
    return jsonb_build_object(
      'ok', true,
      'ignored', true,
      'reason', 'out_of_order',
      'revision', v_existing.menu_revision
    );
  end if;

  delete from public.menu_variants where branch_id = v_branch.id;
  delete from public.menu_items where branch_id = v_branch.id;
  delete from public.menu_categories where branch_id = v_branch.id;

  insert into public.menu_categories (branch_id, category_id, name, description, sort, available)
  select v_branch.id,
         coalesce(nullif(c ->> 'id', ''), md5(c::text)),
         coalesce(nullif(c ->> 'name', ''), 'قسم'),
         nullif(c ->> 'description', ''),
         coalesce(nullif(c ->> 'sort', '')::integer, 0),
         coalesce((c ->> 'available')::boolean, true)
  from jsonb_array_elements(v_cats) c
  on conflict (branch_id, category_id) do nothing;

  -- النسبة المرفوعة مع الصنف هي نسبة الخدمة/الضريبة اللي بتتطبق عليه في الصالة،
  -- محسوبة في البرنامج من قواعد المطعم. لو مش مرفوعة، صفر.
  insert into public.menu_items (branch_id, category_id, item_id, name, description, price, available, sort, image_url, service_rate, tax_rate)
  select v_branch.id,
         coalesce(nullif(c ->> 'id', ''), md5(c::text)),
         coalesce(nullif(i ->> 'id', ''), md5(i::text)),
         coalesce(nullif(i ->> 'name', ''), 'صنف'),
         nullif(i ->> 'description', ''),
         coalesce(nullif(i ->> 'price', '')::numeric, 0),
         coalesce((i ->> 'available')::boolean, true),
         coalesce(nullif(i ->> 'sort', '')::integer, 0),
         nullif(i ->> 'image_url', ''),
         coalesce(nullif(i ->> 'service_rate', '')::numeric, 0),
         coalesce(nullif(i ->> 'tax_rate', '')::numeric, 0)
  from jsonb_array_elements(v_cats) c
  cross join lateral jsonb_array_elements(case when jsonb_typeof(c -> 'items') = 'array' then c -> 'items' else '[]'::jsonb end) i
  on conflict (branch_id, item_id) do update set
    category_id  = excluded.category_id,
    name         = excluded.name,
    description  = excluded.description,
    price        = excluded.price,
    available    = excluded.available,
    sort         = excluded.sort,
    image_url    = excluded.image_url,
    service_rate = excluded.service_rate,
    tax_rate     = excluded.tax_rate;

  insert into public.menu_variants (branch_id, item_id, variant_id, name, price, sort, available)
  select v_branch.id,
         coalesce(nullif(i ->> 'id', ''), md5(i::text)),
         coalesce(nullif(v ->> 'id', ''), md5(v::text)),
         coalesce(nullif(v ->> 'name', ''), 'حجم'),
         coalesce(nullif(v ->> 'price', '')::numeric, 0),
         coalesce(nullif(v ->> 'sort', '')::integer, 0),
         coalesce((v ->> 'available')::boolean, true)
  from jsonb_array_elements(v_cats) c
  cross join lateral jsonb_array_elements(case when jsonb_typeof(c -> 'items') = 'array' then c -> 'items' else '[]'::jsonb end) i
  cross join lateral jsonb_array_elements(case when jsonb_typeof(i -> 'variants') = 'array' then i -> 'variants' else '[]'::jsonb end) v
  on conflict (branch_id, item_id, variant_id) do update set
    name      = excluded.name,
    price     = excluded.price,
    sort      = excluded.sort,
    available = excluded.available;

  select count(*) into v_items from public.menu_items mi where mi.branch_id = v_branch.id;

  insert into public.menus (branch_id, shop_id, menu_revision, currency, is_published, note, source_updated_at, received_at)
  values (v_branch.id, v_branch.shop_id, 1, v_cur, coalesce((v_menu ->> 'published')::boolean, true), nullif(v_menu ->> 'note', ''), v_src, now())
  on conflict (branch_id) do update set
    menu_revision     = public.menus.menu_revision + 1,
    currency          = excluded.currency,
    is_published      = excluded.is_published,
    note              = excluded.note,
    source_updated_at = coalesce(excluded.source_updated_at, public.menus.source_updated_at),
    received_at       = now()
  returning menu_revision into v_revision;

  return jsonb_build_object(
    'ok', true,
    'ignored', false,
    'revision', v_revision,
    'items_count', v_items,
    'received_at', now()
  );
end;
$function$;

-- ----------------------------------------------------------------------------
-- 5) حد المحاولات لصفحة المنيو
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.public_request_allowed بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'public_request_allowed'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.public_request_allowed(p_ip text, p_kind text)
 returns boolean
 language plpgsql
 security definer
 set search_path to ''
as $function$
begin
  if (select count(*) from public.public_requests r
       where r.ip = p_ip and r.kind = p_kind and r.at > now() - interval '1 minute') >= 120 then
    return false;
  end if;

  insert into public.public_requests (ip, kind) values (p_ip, p_kind);

  if random() < 0.01 then
    delete from public.public_requests where at < now() - interval '1 day';
  end if;

  return true;
end;
$function$;

revoke all on function public.public_request_allowed(text, text) from public, anon, authenticated;
grant execute on function public.public_request_allowed(text, text) to service_role;

-- ----------------------------------------------------------------------------
-- 6) الصفحة العامة
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.public_menu بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'public_menu'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.public_menu(p_slug text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_ip     text := public.request_ip();
  v_branch public.branches;
  v_menu   public.menus;
  v_shop   public.shops;
  v_out    jsonb;
begin
  if not public.public_request_allowed(v_ip, 'menu') then
    return jsonb_build_object('ok', false, 'error', 'محاولات كتير. استنى دقيقة وجرّب تاني.');
  end if;

  select * into v_branch from public.branches b where b.menu_slug = lower(trim(coalesce(p_slug, '')));
  if not found then
    return jsonb_build_object('ok', false);
  end if;

  select * into v_menu from public.menus m where m.branch_id = v_branch.id;
  if not found or not v_menu.is_published then
    return jsonb_build_object('ok', false);
  end if;

  select * into v_shop from public.shops s where s.id = v_branch.shop_id;

  select jsonb_build_object(
           'ok', true,
           'revision', v_menu.menu_revision,
           'updated_at', coalesce(v_menu.source_updated_at, v_menu.received_at),
           'currency', v_menu.currency,
           'note', v_menu.note,
           'shop_name', v_shop.name,
           'branch_name', v_branch.name,
           'categories', coalesce((
             select jsonb_agg(jsonb_build_object(
                      'name', c.name,
                      'description', c.description,
                      'available', c.available,
                      'items', coalesce((
                        select jsonb_agg(jsonb_build_object(
                                 'name', i.name,
                                 'description', i.description,
                                 'price', i.price,
                                 'available', i.available,
                                 'image_url', i.image_url,
                                 'variants', coalesce((
                                   select jsonb_agg(jsonb_build_object(
                                            'name', v.name,
                                            'price', v.price,
                                            'available', v.available
                                          ) order by v.sort, v.name)
                                   from public.menu_variants v
                                   where v.branch_id = i.branch_id and v.item_id = i.item_id
                                 ), '[]'::jsonb)
                               ) order by i.sort, i.name)
                        from public.menu_items i
                        where i.branch_id = c.branch_id and i.category_id = c.category_id
                      ), '[]'::jsonb)
                    ) order by c.sort, c.name)
             from public.menu_categories c
             where c.branch_id = v_branch.id
           ), '[]'::jsonb)
         )
  into v_out;

  return v_out;
end;
$function$;

-- حارس: نسخة واحدة بس من public.public_menu_revision بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'public_menu_revision'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.public_menu_revision(p_slug text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_ip     text := public.request_ip();
  v_branch public.branches;
  v_menu   public.menus;
begin
  if not public.public_request_allowed(v_ip, 'menu_revision') then
    return jsonb_build_object('ok', false, 'error', 'محاولات كتير.');
  end if;

  select * into v_branch from public.branches b where b.menu_slug = lower(trim(coalesce(p_slug, '')));
  if not found then
    return jsonb_build_object('ok', false);
  end if;

  select * into v_menu from public.menus m where m.branch_id = v_branch.id;
  if not found or not v_menu.is_published then
    return jsonb_build_object('ok', false);
  end if;

  return jsonb_build_object('ok', true, 'revision', v_menu.menu_revision, 'updated_at', coalesce(v_menu.source_updated_at, v_menu.received_at));
end;
$function$;

revoke all on function public.public_menu(text) from public;
revoke all on function public.public_menu_revision(text) from public;
grant execute on function public.public_menu(text) to anon, authenticated, service_role;
grant execute on function public.public_menu_revision(text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 7) تغيير عنوان المنيو بقرار صاحب المحل
--    ده مش بيتنادى لوحده: بيحرق الرابط القديم اللي الناس معاها.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.regenerate_menu_slug بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'regenerate_menu_slug'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.regenerate_menu_slug(p_branch_id uuid)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_uid  uuid := auth.uid();
  v_slug text;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;

  if not exists (
    select 1 from public.branches b
    where b.id = p_branch_id and b.id in (select public.current_owner_branch_ids())
  ) then
    raise exception 'الفرع ده مش بتاعك' using errcode = '42501';
  end if;

  loop
    v_slug := public.new_menu_slug();
    exit when not exists (select 1 from public.branches b where b.menu_slug = v_slug);
  end loop;

  update public.branches set menu_slug = v_slug where id = p_branch_id;

  return jsonb_build_object('ok', true, 'menu_slug', v_slug, 'menu_url', public.menu_url(v_slug));
end;
$function$;

revoke all on function public.regenerate_menu_slug(uuid) from public;
grant execute on function public.regenerate_menu_slug(uuid) to anon, authenticated, service_role;

commit;



-- ============================================================================
-- [13/36] egsoft-dashboard-login-guards.sql
-- حماية الدخول: المحاولات والحجب
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — حماية تسجيل الدخول (حد المحاولات)
-- ملف تكميلي. بيتنفّذ بعد egsoft-dashboard-owner-login.sql و
-- egsoft-dashboard-branch-login.sql، لأن دوال الدخول هناك بتستخدمه.
-- آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) login_attempts: محاولات دخول الفرع من كل عنوان
--   2) dashboard_login_attempts: محاولات دخول الموقع، ومتى يتحجب الحساب
--   3) دوال القراءة والكتابة اللي دوال الدخول بتناديها
--
-- القواعد:
--   • العنوان بيتخزن كبصمة (sha256)، مش كنص، ومفيش أي بيانات عن الجهاز.
--   • الحجب مؤقت: بعد مدة بيترفع لوحده، والدخول الناجح بيمسح المحاولات.
--   • الحجب متعلق بالحساب + العنوان، عشان محاولات حد تانية ماتقفلش الحساب.
--
-- اتنقل من المشروع الشغال يوم 2026-12-28. أي تغيير هنا لازم يتنفّذ على المشروع
-- كمان، والعكس.
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- محاولات الدخول
-- ----------------------------------------------------------------------------
create sequence if not exists public.login_attempts_id_seq;

create table if not exists public.login_attempts (
  id          bigint not null default nextval('public.login_attempts_id_seq') primary key,
  ip          text not null,
  branch_code text,
  at          timestamptz not null default now()
);
alter sequence public.login_attempts_id_seq owned by public.login_attempts.id;
create index if not exists login_attempts_ip_idx on public.login_attempts (ip, at desc);

create table if not exists public.dashboard_login_attempts (
  kind            text not null,
  account_key     text not null,
  ip_key          text not null,
  failed_count    integer not null default 0,
  blocked_until   timestamptz,
  first_failed_at timestamptz not null default now(),
  last_failed_at  timestamptz not null default now(),
  primary key (kind, account_key, ip_key)
);
create index if not exists dashboard_login_attempts_blocked_idx
  on public.dashboard_login_attempts (kind, account_key, blocked_until);

alter table public.login_attempts enable row level security;
alter table public.dashboard_login_attempts enable row level security;
revoke all on public.login_attempts, public.dashboard_login_attempts from anon, authenticated;
grant all on public.login_attempts, public.dashboard_login_attempts to service_role;

-- ----------------------------------------------------------------------------
-- عنوان الطالب من هيدر الطلب (نفس فكرة request_ip)
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_request_ip بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_request_ip'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.dashboard_request_ip()
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare h jsonb;
begin
  begin
    h := coalesce(current_setting('request.headers', true), '{}')::jsonb;
  exception when others then
    h := '{}'::jsonb;
  end;
  return coalesce(
    nullif(btrim(coalesce(h->>'x-forwarded-for', '')), ''),
    nullif(btrim(coalesce(h->>'x-real-ip', '')), ''),
    'unknown'
  );
end;
$function$;

grant execute on function public.dashboard_request_ip() to service_role;
-- ----------------------------------------------------------------------------
-- بصمة العنوان بدل العنوان نفسه
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_ip_key بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_ip_key'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.dashboard_ip_key()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select encode(extensions.digest(public.dashboard_request_ip(), 'sha256'), 'hex')
$function$;

grant execute on function public.dashboard_ip_key() to service_role;
-- ----------------------------------------------------------------------------
-- مقارنة كلمة السر بالهاش من غير ما تتخزن
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_password_ok بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_password_ok'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.dashboard_password_ok(p_password text, p_hash text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select p_hash is not null
     and extensions.digest(extensions.crypt(coalesce(p_password, ''), p_hash), 'sha256')
       = extensions.digest(p_hash, 'sha256')
$function$;

grant execute on function public.dashboard_password_ok(p_password text, p_hash text) to service_role;
-- ----------------------------------------------------------------------------
-- تسجيل محاولة دخول فاشلة، والحجب بعد عدد معين
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_note_failure بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_note_failure'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.dashboard_note_failure(p_kind text, p_account_key text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_ip    text := public.dashboard_ip_key();
  v_count integer;
  v_wait  interval;
begin
  insert into public.dashboard_login_attempts (kind, account_key, ip_key, failed_count)
  values (p_kind, p_account_key, v_ip, 1)
  on conflict (kind, account_key, ip_key) do update
    set failed_count = public.dashboard_login_attempts.failed_count + 1,
        last_failed_at = now()
  returning failed_count into v_count;

  v_wait := case
    when v_count >= 40 then interval '60 minutes'
    when v_count >= 20 then interval '15 minutes'
    when v_count >= 10 then interval '5 minutes'
    when v_count >= 5  then interval '1 minute'
    else null
  end;

  if v_wait is not null then
    update public.dashboard_login_attempts
       set blocked_until = now() + v_wait
     where kind = p_kind and account_key = p_account_key and ip_key = v_ip;
  end if;
end;
$function$;

grant execute on function public.dashboard_note_failure(p_kind text, p_account_key text) to service_role;
-- ----------------------------------------------------------------------------
-- مسح المحاولات الفاشلة بعد دخول ناجح
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_clear_failures بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_clear_failures'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.dashboard_clear_failures(p_kind text, p_account_key text)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  delete from public.dashboard_login_attempts
  where kind = p_kind and account_key = p_account_key and ip_key = public.dashboard_ip_key()
$function$;

grant execute on function public.dashboard_clear_failures(p_kind text, p_account_key text) to service_role;
-- ----------------------------------------------------------------------------
-- لحد إمتى العنوان ده محجوب
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_ip_blocked_until بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_ip_blocked_until'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.dashboard_ip_blocked_until(p_kind text, p_account_key text)
 RETURNS timestamp with time zone
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select blocked_until
  from public.dashboard_login_attempts
  where kind = p_kind
    and account_key = p_account_key
    and ip_key = public.dashboard_ip_key()
    and blocked_until is not null
    and blocked_until > now()
$function$;

grant execute on function public.dashboard_ip_blocked_until(p_kind text, p_account_key text) to service_role;
-- ----------------------------------------------------------------------------
-- حد محاولات دخول الفرع من نفس العنوان
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.branch_login_allowed بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'branch_login_allowed'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.branch_login_allowed(p_ip text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select
    (select count(*) from public.login_attempts a where a.ip = p_ip and a.at > now() - interval '1 minute') < 10
    and
    (select count(*) from public.login_attempts a where a.ip = p_ip and a.at > now() - interval '1 hour') < 60
$function$;

revoke all on function public.branch_login_allowed(p_ip text) from public;
grant execute on function public.branch_login_allowed(p_ip text) to service_role;
-- ----------------------------------------------------------------------------
-- تسجيل محاولة دخول فرع
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.branch_login_note بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'branch_login_note'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.branch_login_note(p_ip text, p_branch_code text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  insert into public.login_attempts (ip, branch_code) values (p_ip, p_branch_code);
  if random() < 0.02 then
    delete from public.login_attempts where at < now() - interval '1 day';
  end if;
end;
$function$;

revoke all on function public.branch_login_note(p_ip text, p_branch_code text) from public;
grant execute on function public.branch_login_note(p_ip text, p_branch_code text) to service_role;
commit;



-- ============================================================================
-- [14/36] egsoft-dashboard-subscriptions.sql
-- إدارة المنصة والاشتراكات: platform_admins، signing_secrets، subscription_codes
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — الاشتراكات وإدارة المنصة
-- ملف تكميلي. بيتنفّذ بعد egsoft-dashboard-owner-login.sql (لأن الإدارة بتتعرف
-- بحساب الموقع) وقبل egsoft-dashboard-devices.sql (لأن أدوات الإدارة بتستخدم
-- is_platform_admin).
-- آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) platform_admins: إيميلات إدارة المنصة
--   2) signing_secrets: سر توقيع أكواد الاشتراك
--   3) subscription_codes: الأكواد الصادرة لكل فرع وشهر
--   4) is_platform_admin وget_subscription_secret
--   5) issue_subscription_code وlist_subscription_codes
--   6) branch_subscription_ok وenforce_branch_subscription + التريجر اللي بيرفض
--      رفع الساعات من فرع اشتراكه خلص (لما الحماية تكون مفتوحة في الإعدادات)
--   7) create_branch_for_owner وlist_branch_menus
--
-- القواعد:
--   • إدارة المنصة بتتعرف بالإيميل من توكن الدخول، ومفيش أي علم في الكود.
--   • سر التوقيع مش في الملفات: بيتحط لكل مشروع لوحده، والدوال بتقراه من
--     signing_secrets. لو مفيش سر، get_subscription_secret بترجّع فراغ.
--   • الحماية مقفولة افتراضيًا: enforce_branch_subscription بيقرا المفتاح
--     enforce_subscription من app_settings، ولو مش موجود مابيرفضش حاجة.
--   • الكود صالح لشهر واحد، وبيتقفل بكوده (branch_code) مش بمعرّفه.
--
-- اتنقل من المشروع الشغال يوم 2026-12-28. أي تغيير هنا لازم يتنفّذ على المشروع
-- كمان، والعكس.
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- إدارة المنصة والاشتراكات
-- ----------------------------------------------------------------------------
create table if not exists public.platform_admins (
  email    text primary key,
  note     text,
  added_at timestamptz not null default now()
);

-- السر نفسه مش في الملف: بيتحط لكل مشروع لوحده، والدوال بتقراه من هنا.
create table if not exists public.signing_secrets (
  name       text primary key,
  secret     text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.subscription_codes (
  id              uuid primary key default gen_random_uuid(),
  branch_code     text not null,
  branch_id       uuid references public.branches (id) on delete set null,
  period_month    date not null,
  expires_on      date not null,
  code            text not null,
  issued_by       uuid references auth.users (id) on delete set null,
  issued_by_email text,
  issued_at       timestamptz not null default now(),
  revoked_at      timestamptz
);
create index if not exists subscription_codes_branch_idx
  on public.subscription_codes (upper(branch_code), issued_at desc);

alter table public.platform_admins enable row level security;
alter table public.signing_secrets enable row level security;
alter table public.subscription_codes enable row level security;
revoke all on public.platform_admins, public.signing_secrets, public.subscription_codes from anon, authenticated;
grant all on public.platform_admins, public.signing_secrets, public.subscription_codes to service_role;

-- ----------------------------------------------------------------------------
-- الحساب ده من إدارة المنصة ولا لأ
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.is_platform_admin بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'is_platform_admin'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.is_platform_admin()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1
    from public.platform_admins a
    where lower(a.email) = lower(coalesce(auth.jwt() ->> 'email', ''))
  )
$function$;

revoke all on function public.is_platform_admin() from public;
grant execute on function public.is_platform_admin() to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- سر توقيع أكواد الاشتراك (لإدارة المنصة بس)
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.get_subscription_secret بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'get_subscription_secret'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.get_subscription_secret()
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_secret text;
begin
  if not public.is_platform_admin() then
    raise exception 'مش متاح للحساب ده' using errcode = '42501';
  end if;
  select s.secret into v_secret from public.signing_secrets s where s.name = 'subscription_v1';
  return v_secret;
end;
$function$;

revoke all on function public.get_subscription_secret() from public;
grant execute on function public.get_subscription_secret() to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- إصدار كود اشتراك لفرع عن شهر
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.issue_subscription_code بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','date'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'issue_subscription_code'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.issue_subscription_code(p_branch_code text, p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_code        text := upper(trim(coalesce(p_branch_code, '')));
  v_month       date;
  v_expires     date;
  v_secret      text;
  v_stamp       text;
  v_sig         text;
  v_full        text;
  v_branch_id   uuid;
  v_email       text;
  v_row         public.subscription_codes;
begin
  if not public.is_platform_admin() then
    raise exception 'مش متاح للحساب ده' using errcode = '42501';
  end if;

  if v_code = '' then
    raise exception 'اكتب كود الفرع';
  end if;

  if p_month is null then
    raise exception 'اختار الشهر';
  end if;

  v_month   := date_trunc('month', p_month)::date;
  v_expires := (v_month + interval '1 month' - interval '1 day')::date;
  v_stamp   := to_char(v_expires, 'YYYYMMDD');

  select s.secret into v_secret from public.signing_secrets s where s.name = 'subscription_v1';
  if v_secret is null then
    raise exception 'مفتاح التوقيع مش موجود';
  end if;

  v_sig  := upper(substr(encode(extensions.hmac('EGS1|' || v_code || '|' || v_stamp, v_secret, 'sha256'), 'hex'), 1, 16));
  v_full := 'EGS1-' || v_code || '-' || v_stamp || '-' || v_sig;

  select b.id into v_branch_id from public.branches b where upper(b.code) = v_code limit 1;
  select u.email into v_email from auth.users u where u.id = auth.uid();

  insert into public.subscription_codes (branch_code, branch_id, period_month, expires_on, code, issued_by, issued_by_email)
  values (v_code, v_branch_id, v_month, v_expires, v_full, auth.uid(), v_email)
  returning * into v_row;

  return jsonb_build_object(
    'ok', true,
    'id', v_row.id,
    'branch_code', v_row.branch_code,
    'branch_found', v_branch_id is not null,
    'period_month', v_row.period_month,
    'expires_on', v_row.expires_on,
    'code', v_row.code,
    'issued_at', v_row.issued_at,
    'issued_by_email', v_row.issued_by_email
  );
end;
$function$;

revoke all on function public.issue_subscription_code(p_branch_code text, p_month date) from public;
grant execute on function public.issue_subscription_code(p_branch_code text, p_month date) to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- آخر أكواد الاشتراك الصادرة
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.list_subscription_codes بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['integer'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'list_subscription_codes'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.list_subscription_codes(p_limit integer DEFAULT 200)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_limit integer := least(greatest(coalesce(p_limit, 200), 1), 500);
  v_rows  jsonb;
begin
  if not public.is_platform_admin() then
    raise exception 'مش متاح للحساب ده' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(row_to_json(t) order by t.issued_at desc), '[]'::jsonb)
  into v_rows
  from (
    select c.id, c.branch_code, c.period_month, c.expires_on, c.code,
           c.issued_at, c.issued_by_email, c.revoked_at,
           (c.expires_on < (now() at time zone 'utc')::date) as expired,
           b.name as branch_name
    from public.subscription_codes c
    left join public.branches b on b.id = c.branch_id
    order by c.issued_at desc
    limit v_limit
  ) t;

  return v_rows;
end;
$function$;

revoke all on function public.list_subscription_codes(p_limit integer) from public;
grant execute on function public.list_subscription_codes(p_limit integer) to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- الفرع مشترك لحد النهارده ولا لأ
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.branch_subscription_ok بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'branch_subscription_ok'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.branch_subscription_ok(p_branch_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1
    from public.subscription_codes c
    join public.branches b on upper(b.code) = upper(c.branch_code)
    where b.id = p_branch_id
      and c.revoked_at is null
      and c.expires_on >= (now() at time zone 'utc')::date
  )
$function$;

revoke all on function public.branch_subscription_ok(p_branch_id uuid) from public;
grant execute on function public.branch_subscription_ok(p_branch_id uuid) to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- تريجر: بيرفض رفع الساعات من فرع اشتراكه خلص، لما الحماية تكون مفتوحة
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.enforce_branch_subscription بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'enforce_branch_subscription'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.enforce_branch_subscription()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_on text;
begin
  select s.value into v_on from public.app_settings s where s.key = 'enforce_subscription';
  if coalesce(v_on, 'false') <> 'true' then
    return new;
  end if;

  if public.branch_subscription_ok(new.branch_id) then
    return new;
  end if;

  raise exception 'اشتراك الفرع ده منتهي أو مش متسجل. راجع صاحب النظام.' using errcode = '42501';
end;
$function$;

grant execute on function public.enforce_branch_subscription() to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- إدارة المنصة: تشغيل أو إيقاف كود التنصيب لمحل
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.admin_set_shop_install_required بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','boolean'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'admin_set_shop_install_required'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.admin_set_shop_install_required(p_shop_code text, p_on boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_shop public.shops;
begin
  if to_regclass('public.platform_admins') is null then
    raise exception 'شغّل ملف أكواد الاشتراك (subscription-codes) الأول';
  end if;

  if not exists (
    select 1 from public.platform_admins a
    where lower(a.email) = lower(coalesce(auth.jwt() ->> 'email', ''))
  ) then
    raise exception 'مش متاح للحساب ده' using errcode = '42501';
  end if;

  select * into v_shop from public.shops s where upper(s.code) = upper(trim(coalesce(p_shop_code, '')));
  if not found then
    raise exception 'كود المتجر غلط';
  end if;

  update public.shops set require_install_code = coalesce(p_on, false) where id = v_shop.id;

  return jsonb_build_object('ok', true, 'shop_code', v_shop.code, 'require_install_code', coalesce(p_on, false));
end;
$function$;

revoke all on function public.admin_set_shop_install_required(p_shop_code text, p_on boolean) from public;
grant execute on function public.admin_set_shop_install_required(p_shop_code text, p_on boolean) to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- صاحب المحل يضيف فرع لنفسه
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.create_branch_for_owner بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'create_branch_for_owner'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.create_branch_for_owner(p_name text, p_currency text DEFAULT 'EGP'::text, p_timezone text DEFAULT 'Africa/Cairo'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid    uuid := auth.uid();
  v_shop   public.shops;
  v_branch public.branches;
  v_code   text;
  v_cur    text := upper(coalesce(nullif(trim(p_currency), ''), 'EGP'));
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;
  if coalesce(trim(p_name), '') = '' then
    raise exception 'اكتب اسم الفرع';
  end if;
  if v_cur not in ('EGP', 'SAR') then
    raise exception 'العملة لازم تكون EGP أو SAR';
  end if;

  select * into v_shop from public.shops s where s.owner_id = v_uid limit 1;
  if not found then
    raise exception 'مفيش متجر مربوط بحسابك';
  end if;

  v_code := public.new_install_code();

  insert into public.branches (shop_id, name, currency, timezone, owner_id, install_code, install_code_created_at)
  values (v_shop.id, trim(p_name), v_cur, coalesce(nullif(trim(p_timezone), ''), 'Africa/Cairo'), v_uid, v_code, now())
  returning * into v_branch;

  return jsonb_build_object(
    'ok', true,
    'branch_id', v_branch.id,
    'branch_code', v_branch.code,
    'install_code', v_code,
    'install_code_required', v_shop.require_install_code
  );
end;
$function$;

revoke all on function public.create_branch_for_owner(p_name text, p_currency text, p_timezone text) from public;
grant execute on function public.create_branch_for_owner(p_name text, p_currency text, p_timezone text) to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- روابط منيو الفروع لصاحب المحل
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.list_branch_menus بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'list_branch_menus'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.list_branch_menus()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid  uuid := auth.uid();
  v_rows jsonb;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;

  select coalesce(jsonb_agg(row_to_json(t) order by t.created_at), '[]'::jsonb)
  into v_rows
  from (
    select b.id, b.name, b.menu_slug,
           public.menu_url(b.menu_slug) as menu_url,
           coalesce(m.menu_revision, 0) as revision,
           coalesce(m.is_published, false) as is_published,
           coalesce(m.source_updated_at, m.received_at) as updated_at,
           (select count(*) from public.menu_items i where i.branch_id = b.id) as items_count,
           b.created_at
    from public.branches b
    left join public.menus m on m.branch_id = b.id
    where b.id in (select public.current_owner_branch_ids())
  ) t;

  return v_rows;
end;
$function$;

revoke all on function public.list_branch_menus() from public;
grant execute on function public.list_branch_menus() to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- التريجر اللي بيرفض رفع الساعات من فرع اشتراكه خلص (لما الحماية مفتوحة)
-- بعد تعريف الدالة، وإلا الإنشاء بيفشل.
-- ----------------------------------------------------------------------------
drop trigger if exists hourly_summaries_subscription_check on public.hourly_summaries;
create trigger hourly_summaries_subscription_check
  before insert or update on public.hourly_summaries
  for each row execute function public.enforce_branch_subscription();

commit;



-- ============================================================================
-- [15/36] egsoft-dashboard-devices.sql
-- أجهزة الفرع ونقلها وأكواد التنصيب
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — أجهزة الفرع ونقلها
-- ملف تكميلي. بيتنفّذ بعد egsoft-dashboard-table-qr.sql (لأنه بيعمل device_audit
-- وأعمدة الجهاز المعتمد) وبعد egsoft-dashboard-subscriptions.sql (لأن أدوات
-- الإدارة بتستخدم is_platform_admin).
-- آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) device_move_requests: طلب نقل الفرع من جهاز لجهاز
--   2) device_state: التطبيق بيسأل: أنا معتمد؟ وفي طلب مستني؟
--   3) request_device_move: التطبيق بيطلب النقل
--   4) list_device_requests وlist_branch_devices وdecide_device_request: إدارة المنصة
--   5) new_install_code وreissue_install_code وlist_branch_install_codes
--
-- القواعد:
--   • نقل الجهاز بيحصل بموافقة إدارة المنصة، ومش من التطبيق لوحده.
--   • القبول بيسلّم الفرع للجهاز الجديد، والجهاز القديم مابقاش يرفع (DVC01).
--   • طلب واحد مستني لكل فرع في نفس الوقت (unique index على الحالة pending).
--   • كود التنصيب بيتحرق بعد الاستخدام، وإعادة الإصدار بتعمل كود جديد.
--
-- اتنقل من المشروع الشغال يوم 2026-12-28. أي تغيير هنا لازم يتنفّذ على المشروع
-- كمان، والعكس.
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- طلبات نقل الجهاز
-- ----------------------------------------------------------------------------
create table if not exists public.device_move_requests (
  id                uuid primary key default gen_random_uuid(),
  branch_id         uuid not null references public.branches (id) on delete cascade,
  from_machine_id   text,
  to_machine_id     text not null,
  to_machine_label  text,
  state             text not null default 'pending'
                      check (state in ('pending', 'approved', 'refused')),
  requested_at      timestamptz not null default now(),
  decided_at        timestamptz,
  decided_by        uuid,
  decided_by_email  text,
  refuse_reason     text,
  decision          text
);
-- طلب واحد مستني لكل فرع في نفس الوقت
create unique index if not exists device_move_one_pending_idx
  on public.device_move_requests (branch_id) where state = 'pending';
create index if not exists device_move_branch_idx
  on public.device_move_requests (branch_id, requested_at desc);

alter table public.device_move_requests enable row level security;
revoke all on public.device_move_requests from anon, authenticated;
grant all on public.device_move_requests to service_role;

-- ----------------------------------------------------------------------------
-- حالة الجهاز المعتمد للفرع، وفي طلب نقل مستني ولا لأ
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.device_state بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'device_state'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.device_state(p_branch_id uuid, p_machine_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch public.branches;
  v_req    public.device_move_requests;
  v_state  text;
begin
  select * into v_branch from public.branches b where b.id = p_branch_id;
  if not found then
    return jsonb_build_object('approved', false, 'state', 'unknown');
  end if;

  if v_branch.handed_over_at is not null then
    return jsonb_build_object(
      'approved', false,
      'state', 'handed_over',
      'start_over', true,
      'machine_id', p_machine_id,
      'handed_over_at', v_branch.handed_over_at,
      'handed_over_to_machine_id', v_branch.handed_over_to_machine_id
    );
  end if;

  if coalesce(v_branch.approved_machine_id, '') = '' then
    return jsonb_build_object(
      'approved', false,
      'state', 'unbound',
      'machine_id', p_machine_id,
      'approved_machine_id', null
    );
  end if;

  if v_branch.approved_machine_id = coalesce(p_machine_id, '') then
    return jsonb_build_object(
      'approved', true,
      'state', 'bound',
      'machine_id', p_machine_id,
      'approved_machine_id', v_branch.approved_machine_id,
      'approved_machine_label', v_branch.approved_machine_label,
      'approved_at', v_branch.approved_at
    );
  end if;

  select * into v_req
  from public.device_move_requests r
  where r.branch_id = p_branch_id
    and r.to_machine_id = coalesce(p_machine_id, '')
  order by r.requested_at desc
  limit 1;

  if not found then
    return jsonb_build_object(
      'approved', false,
      'state', 'moved',
      'machine_id', p_machine_id,
      'approved_machine_id', v_branch.approved_machine_id
    );
  end if;

  v_state := case v_req.state
               when 'pending'  then 'pending'
               when 'approved' then 'moved'
               else 'refused'
             end;

  return jsonb_build_object(
    'approved', false,
    'state', v_state,
    'machine_id', p_machine_id,
    'approved_machine_id', v_branch.approved_machine_id,
    'request_id', v_req.id,
    'requested_at', v_req.requested_at,
    'decided_at', v_req.decided_at,
    'reason', v_req.refuse_reason
  );
end;
$function$;

revoke all on function public.device_state(p_branch_id uuid, p_machine_id text) from public;
grant execute on function public.device_state(p_branch_id uuid, p_machine_id text) to service_role;
-- ----------------------------------------------------------------------------
-- إدارة المنصة: أجهزة الفروع وطلبات النقل
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.list_branch_devices بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'list_branch_devices'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.list_branch_devices()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_rows jsonb;
begin
  if not public.is_platform_admin() then
    raise exception 'الحساب ده مش أدمن' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(row_to_json(t) order by t.branch_name), '[]'::jsonb)
  into v_rows
  from (
    select b.id as branch_id, b.name as branch_name, b.code as branch_code, s.name as shop_name,
           b.approved_machine_id, b.approved_machine_label, b.approved_at, b.last_seen_at,
           b.handed_over_at, b.handed_over_to_machine_id,
           (select r.state from public.device_move_requests r
             where r.branch_id = b.id order by r.requested_at desc limit 1) as last_request_state
    from public.branches b
    join public.shops s on s.id = b.shop_id
  ) t;

  return v_rows;
end;
$function$;

revoke all on function public.list_branch_devices() from public;
grant execute on function public.list_branch_devices() to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- إدارة المنصة: طلبات نقل الجهاز المستنية
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.list_device_requests بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['integer'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'list_device_requests'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.list_device_requests(p_limit integer DEFAULT 200)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_rows jsonb;
begin
  if not public.is_platform_admin() then
    raise exception 'الحساب ده مش أدمن' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(row_to_json(t)), '[]'::jsonb)
  into v_rows
  from (
    select r.id,
           r.branch_id,
           b.name  as branch_name,
           b.code  as branch_code,
           s.name  as shop_name,
           r.from_machine_id,
           r.to_machine_id,
           r.to_machine_label,
           r.state,
           r.decision,
           b.handed_over_at,
           b.handed_over_to_machine_id,
           r.requested_at,
           r.decided_at,
           r.decided_by_email,
           r.refuse_reason
    from public.device_move_requests r
    join public.branches b on b.id = r.branch_id
    join public.shops s on s.id = b.shop_id
    order by (r.state = 'pending') desc, r.requested_at desc
    limit greatest(1, least(coalesce(p_limit, 200), 500))
  ) t;

  return v_rows;
end;
$function$;

revoke all on function public.list_device_requests(p_limit integer) from public;
grant execute on function public.list_device_requests(p_limit integer) to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- إدارة المنصة: قبول أو رفض نقل الجهاز، والقبول بيسلّم الفرع للجهاز الجديد
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.decide_device_request بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'decide_device_request'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.decide_device_request(p_request_id uuid, p_decision text, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_req      public.device_move_requests;
  v_decision text := lower(trim(coalesce(p_decision, '')));
  v_reason   text := nullif(left(trim(coalesce(p_reason, '')), 200), '');
  v_email    text := coalesce(auth.jwt() ->> 'email', '');
  v_uid      uuid := auth.uid();
begin
  if not public.is_platform_admin() then
    raise exception 'الحساب ده مش أدمن' using errcode = '42501';
  end if;

  if v_decision not in ('handover', 'replacement', 'refuse') then
    return jsonb_build_object('ok', false, 'error', 'القرار لازم يكون handover أو replacement أو refuse.');
  end if;

  select * into v_req from public.device_move_requests r where r.id = p_request_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'الطلب مش موجود.');
  end if;

  if v_req.state <> 'pending' then
    return jsonb_build_object('ok', false, 'error', 'الطلب ده اتقرر خلاص.', 'state', v_req.state);
  end if;

  -- استبدال جهاز: نفس المحل، الجهاز المعتمد بيتغيّر وبس
  if v_decision = 'replacement' then
    update public.branches
       set approved_machine_id = v_req.to_machine_id,
           approved_machine_label = v_req.to_machine_label,
           approved_at = now()
     where id = v_req.branch_id;

    update public.device_move_requests
       set state = 'approved',
           decision = 'replacement',
           decided_at = now(),
           decided_by = v_uid,
           decided_by_email = v_email
     where id = v_req.id;

    insert into public.device_audit (branch_id, request_id, action, actor_id, actor_email, detail)
    values (v_req.branch_id, v_req.id, 'replacement', v_uid, v_email,
            jsonb_build_object('from_machine_id', v_req.from_machine_id, 'to_machine_id', v_req.to_machine_id));

    return jsonb_build_object('ok', true, 'state', 'bound', 'decision', 'replacement');
  end if;

  -- رفض: كل حاجة زي ما هي
  if v_decision = 'refuse' then
    update public.device_move_requests
       set state = 'refused',
           decision = 'refuse',
           decided_at = now(),
           decided_by = v_uid,
           decided_by_email = v_email,
           refuse_reason = coalesce(v_reason, 'مرفوض')
     where id = v_req.id;

    insert into public.device_audit (branch_id, request_id, action, actor_id, actor_email, detail)
    values (v_req.branch_id, v_req.id, 'refuse', v_uid, v_email,
            jsonb_build_object('to_machine_id', v_req.to_machine_id, 'reason', coalesce(v_reason, 'مرفوض')));

    return jsonb_build_object('ok', true, 'state', 'refused', 'decision', 'refuse');
  end if;

  -- تسليم: الفرع ده بيقف على الجهاز ده، والتطبيق بيبدأ من الأول كمتجر جديد
  update public.branches
     set ingest_key = replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''),
         handed_over_at = now(),
         handed_over_to_machine_id = v_req.to_machine_id,
         handed_over_request_id = v_req.id
   where id = v_req.branch_id;

  update public.menus set is_published = false where branch_id = v_req.branch_id;
  update public.dining_tables set is_active = false where branch_id = v_req.branch_id;
  delete from public.branch_sessions where branch_id = v_req.branch_id;

  update public.table_orders
     set status = 'expired', decided_at = now()
   where branch_id = v_req.branch_id and status = 'pending';

  update public.device_move_requests
     set state = 'approved',
         decision = 'handover',
         decided_at = now(),
         decided_by = v_uid,
         decided_by_email = v_email
   where id = v_req.id;

  insert into public.device_audit (branch_id, request_id, action, actor_id, actor_email, detail)
  values (v_req.branch_id, v_req.id, 'handover', v_uid, v_email,
          jsonb_build_object('from_machine_id', v_req.from_machine_id, 'to_machine_id', v_req.to_machine_id));

  return jsonb_build_object('ok', true, 'state', 'handed_over', 'decision', 'handover');
end;
$function$;

revoke all on function public.decide_device_request(p_request_id uuid, p_decision text, p_reason text) from public;
grant execute on function public.decide_device_request(p_request_id uuid, p_decision text, p_reason text) to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- التطبيق بيطلب نقل الفرع لجهاز تاني
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.request_device_move بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'request_device_move'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.request_device_move(p_branch_id uuid, p_ingest_key text, p_machine_id text, p_machine_label text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch  public.branches;
  v_machine text := trim(coalesce(p_machine_id, ''));
  v_label   text := nullif(left(trim(coalesce(p_machine_label, '')), 80), '');
  v_req     public.device_move_requests;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  if length(v_machine) < 8 or length(v_machine) > 128 or v_machine !~ '^[A-Za-z0-9._:-]+$' then
    return jsonb_build_object('ok', false, 'error', 'رقم الجهاز مش مظبوط.');
  end if;

  if v_branch.handed_over_at is not null then
    return jsonb_build_object(
      'ok', false,
      'state', 'handed_over',
      'error', 'الفرع ده اتسلّم خلاص. لازم تبدأ من الأول كمتجر جديد.',
      'handed_over_at', v_branch.handed_over_at
    );
  end if;

  -- أول تنصيب: بنربط الجهاز على طول
  if coalesce(v_branch.approved_machine_id, '') = '' then
    update public.branches
       set approved_machine_id = v_machine,
           approved_machine_label = v_label,
           approved_at = now()
     where id = v_branch.id;

    insert into public.device_audit (branch_id, action, actor_email, detail)
    values (v_branch.id, 'first_bind', null,
            jsonb_build_object('machine_id', v_machine, 'machine_label', v_label));

    return jsonb_build_object('ok', true, 'state', 'bound', 'first_bind', true, 'machine_id', v_machine);
  end if;

  if v_branch.approved_machine_id = v_machine then
    return jsonb_build_object('ok', true, 'state', 'bound', 'first_bind', false, 'machine_id', v_machine);
  end if;

  insert into public.device_move_requests (branch_id, from_machine_id, to_machine_id, to_machine_label)
  values (v_branch.id, v_branch.approved_machine_id, v_machine, v_label)
  on conflict (branch_id) where state = 'pending' do update
    set to_machine_id = excluded.to_machine_id,
        to_machine_label = excluded.to_machine_label,
        from_machine_id = excluded.from_machine_id,
        requested_at = now()
  returning * into v_req;

  return jsonb_build_object(
    'ok', true,
    'state', 'pending',
    'request_id', v_req.id,
    'requested_at', v_req.requested_at,
    'machine_id', v_machine
  );
end;
$function$;

revoke all on function public.request_device_move(p_branch_id uuid, p_ingest_key text, p_machine_id text, p_machine_label text) from public;
grant execute on function public.request_device_move(p_branch_id uuid, p_ingest_key text, p_machine_id text, p_machine_label text) to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- كود تنصيب جديد (حروف وأرقام من غير اللي بتتلخبط)
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.new_install_code بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'new_install_code'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.new_install_code()
 RETURNS text
 LANGUAGE plpgsql
AS $function$
declare
  alphabet text := '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
  out_code text := '';
  i integer;
begin
  for i in 1..8 loop
    out_code := out_code || substr(alphabet, 1 + floor(random() * length(alphabet))::int, 1);
  end loop;
  return out_code;
end;
$function$;

revoke all on function public.new_install_code() from public;
grant execute on function public.new_install_code() to service_role;
-- ----------------------------------------------------------------------------
-- إصدار كود تنصيب جديد لفرع (بيحرق القديم)
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.reissue_install_code بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'reissue_install_code'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.reissue_install_code(p_branch_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid    uuid := auth.uid();
  v_branch public.branches;
  v_code   text;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;

  select * into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.id in (select public.current_owner_branch_ids());

  if not found then
    raise exception 'الفرع ده مش بتاعك' using errcode = '42501';
  end if;

  v_code := public.new_install_code();

  update public.branches
     set install_code = v_code,
         install_code_created_at = now(),
         install_code_used_at = null
   where id = v_branch.id;

  return jsonb_build_object('ok', true, 'branch_id', v_branch.id, 'branch_code', v_branch.code, 'install_code', v_code);
end;
$function$;

revoke all on function public.reissue_install_code(p_branch_id uuid) from public;
grant execute on function public.reissue_install_code(p_branch_id uuid) to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- أكواد التنصيب لكل فرع
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.list_branch_install_codes بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'list_branch_install_codes'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.list_branch_install_codes()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid   uuid := auth.uid();
  v_rows  jsonb;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;

  select coalesce(jsonb_agg(row_to_json(t) order by t.created_at), '[]'::jsonb)
  into v_rows
  from (
    select b.id, b.name, b.code, b.currency,
           (b.install_code is not null and b.install_code_used_at is null) as install_pending,
           b.install_code_created_at, b.install_code_used_at,
           b.last_seen_at, b.created_at,
           s.require_install_code
    from public.branches b
    join public.shops s on s.id = b.shop_id
    where b.id in (select public.current_owner_branch_ids())
    order by b.created_at
  ) t;

  return v_rows;
end;
$function$;

revoke all on function public.list_branch_install_codes() from public;
grant execute on function public.list_branch_install_codes() to anon, authenticated, service_role;
commit;



-- ============================================================================
-- [16/36] egsoft-dashboard-maintenance.sql
-- الصيانة: التقرير والتنظيف وتجميع الساعات القديمة
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — صيانة البيانات وتجميع الساعات القديمة
-- ملف تكميلي. بيتنفّذ في الآخر، لأنه بيشتغل على الجداول اللي الملفات اللي قبله
-- عملتها (hourly_summaries وtable_orders وcomplaints وsync_requests).
-- آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) maintenance_config: إعدادات التنظيف (الحجم، النسبة، الشهور المحفوظة)
--   2) maintenance_tables: الجداول اللي مسموح تتنضف، وعمود الوقت بتاعها
--   3) maintenance_audit: سجل كل تشغيلة تنظيف
--   4) maintenance_report وmaintenance_live_bytes: تقرير الحجم والقديم
--   5) run_storage_cleanup: التنظيف الدوري
--   6) rollup_old_hours: تجميع ساعات الأيام القديمة في صف واحد لكل يوم
--
-- القواعد:
--   • فيه جداول محمية مابتتنضفش أبدًا (المحل، الفرع، المنيو، الموظفين، الأجهزة،
--     الاشتراكات، الفواتير) — maintenance_is_protected هي القائمة.
--   • التنظيف بيقف لو الجدول مقفول (مش بيستنى ورا التطبيق)، وبيعيد المحاولة بعدين.
--   • كل تشغيلة بتتسجل في maintenance_audit بحجم قبل وبعد وعدد الصفوف المحذوفة.
--   • التجميع بيحافظ على آخر صف لكل يوم، ومابيلمسش أي يوم لسه في الفترة المحفوظة.
--
-- اتنقل من المشروع الشغال يوم 2026-12-28. أي تغيير هنا لازم يتنفّذ على المشروع
-- كمان، والعكس.
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- إعدادات التنظيف وسجله
-- ----------------------------------------------------------------------------
create table if not exists public.maintenance_config (
  id                  boolean primary key default true check (id),
  enabled             boolean not null default true,
  size_limit_mb       integer not null default 450,
  target_percent      integer not null default 80,
  keep_months         integer not null default 3,
  batch_size          integer not null default 5000,
  max_months_per_run  integer not null default 12,
  updated_at          timestamptz not null default now(),
  constraint maintenance_config_sane check (
    size_limit_mb between 1 and 1000000
    and target_percent between 1 and 100
    and keep_months >= 1
    and batch_size between 100 and 100000
    and max_months_per_run between 1 and 120
  )
);

-- الصف الوحيد اللي التنظيف بيقرا منه. القيم دي هي الافتراضية اللي شغالة.
insert into public.maintenance_config (id) values (true) on conflict (id) do nothing;

create table if not exists public.maintenance_tables (
  table_name  text primary key,
  time_column text,
  enabled     boolean not null default true,
  notes       text
);

-- الجداول اللي مسموح تتنضف، وعمود الوقت اللي بيتحسب عليه.
-- الجداول المحمية (المحل والفرع والمنيو والموظفين والأجهزة والاشتراكات) مش هنا.
insert into public.maintenance_tables (table_name, time_column) values
  ('complaints', null),
  ('dashboard_login_attempts', 'last_failed_at'),
  ('hourly_summaries', null),
  ('sync_requests', null),
  ('table_orders', null)
on conflict (table_name) do nothing;

create sequence if not exists public.maintenance_audit_id_seq;

create table if not exists public.maintenance_audit (
  id             bigint not null default nextval('public.maintenance_audit_id_seq') primary key,
  run_at         timestamptz not null default now(),
  outcome        text not null,
  table_name     text,
  month_start    date,
  rows_deleted   bigint,
  live_before_mb numeric(12, 2),
  live_after_mb  numeric(12, 2),
  detail         text
);
alter sequence public.maintenance_audit_id_seq owned by public.maintenance_audit.id;
create index if not exists maintenance_audit_run_at_idx on public.maintenance_audit (run_at desc);

alter table public.maintenance_config enable row level security;
alter table public.maintenance_tables enable row level security;
alter table public.maintenance_audit enable row level security;
revoke all on public.maintenance_config, public.maintenance_tables, public.maintenance_audit from anon, authenticated;
grant all on public.maintenance_config, public.maintenance_tables, public.maintenance_audit to service_role;

-- ----------------------------------------------------------------------------
-- الجدول ده محمي من التنظيف (بيانات المحل والأمان)
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.maintenance_is_protected بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'maintenance_is_protected'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.maintenance_is_protected(p_table text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select coalesce(p_table ~* '(^|_)(shop|branch|licen[cs]e|licen[cs]ing|owner|account|user|auth|role|permission|menu|product|item|setting|staff|employee|device|subscription|plan|payment_method|invoice|receipt)(s|es)?(_|$)', false)
$function$;

grant execute on function public.maintenance_is_protected(p_table text) to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- العمود الزمني اللي التنظيف بيتحسب عليه
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.maintenance_time_column بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'maintenance_time_column'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.maintenance_time_column(p_table text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select c.column_name
  from information_schema.columns c
  where c.table_schema = 'public'
    and c.table_name   = p_table
    and c.data_type in ('timestamp with time zone', 'timestamp without time zone', 'date')
  order by coalesce(array_position(
             array['created_at','inserted_at','recorded_at','occurred_at','logged_at',
                   'attempted_at','synced_at','event_time','ts','timestamp',
                   'created_on','date','updated_at']::text[],
             c.column_name), 999),
           c.ordinal_position
  limit 1
$function$;

grant execute on function public.maintenance_time_column(p_table text) to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- حجم البيانات الحية (من غير فراغات)
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.maintenance_live_bytes بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'maintenance_live_bytes'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.maintenance_live_bytes()
 RETURNS bigint
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  r     record;
  total bigint := 0;
  part  bigint;
begin
  for r in
    select n.nspname as schema_name, c.relname as table_name, c.oid
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where c.relkind = 'r'
      and n.nspname not in ('pg_catalog', 'information_schema')
      and n.nspname not like 'pg\_toast%'
      and n.nspname not like 'pg\_temp%'
  loop
    begin
      part := public.maintenance_table_live_bytes(r.schema_name, r.table_name, null);
      total := total + coalesce(part, 0);
    exception when others then
      -- cannot read it (permissions, odd relkind): count its physical size
      -- instead, which can only make the estimate larger and the trimming
      -- more cautious.
      total := total + pg_total_relation_size(r.oid);
    end;
  end loop;
  return total;
end
$function$;

revoke all on function public.maintenance_live_bytes() from public;
grant execute on function public.maintenance_live_bytes() to service_role;
-- ----------------------------------------------------------------------------
-- حجم البيانات الحية لجدول واحد
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.maintenance_table_live_bytes بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text','bigint'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'maintenance_table_live_bytes'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.maintenance_table_live_bytes(p_schema text, p_table text, p_rows_baseline bigint DEFAULT NULL::bigint)
 RETURNS bigint
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_oid    oid := to_regclass(format('%I.%I', p_schema, p_table));
  v_rows   bigint;
  v_width  numeric;
  v_heap   numeric;
  v_idx    bigint;
  v_toast  bigint;
  v_scale  numeric;
begin
  if v_oid is null then
    return null;
  end if;

  execute format('select count(*) from %I.%I', p_schema, p_table) into v_rows;

  if v_rows = 0 then
    return 0;
  end if;

  -- average stored row width, from a 2% page sample (cheap)
  execute format('select avg(pg_column_size(x)) from %I.%I x tablesample system (2)',
                 p_schema, p_table)
     into v_width;

  -- tiny tables can come back empty from a sample: read up to 1000 rows
  if v_width is null then
    execute format('select avg(pg_column_size(x)) from (select * from %I.%I limit 1000) x',
                   p_schema, p_table)
       into v_width;
  end if;

  v_heap  := coalesce(v_width, 0) * v_rows;
  v_idx   := pg_indexes_size(v_oid);
  v_toast := greatest(pg_total_relation_size(v_oid) - pg_relation_size(v_oid) - v_idx, 0);

  v_scale := case
               when p_rows_baseline is null or p_rows_baseline <= 0 then 1::numeric
               else least(1::numeric, v_rows::numeric / p_rows_baseline::numeric)
             end;

  return (v_heap + (v_idx + v_toast) * v_scale)::bigint;
end
$function$;

revoke all on function public.maintenance_table_live_bytes(p_schema text, p_table text, p_rows_baseline bigint) from public;
grant execute on function public.maintenance_table_live_bytes(p_schema text, p_table text, p_rows_baseline bigint) to service_role;
-- ----------------------------------------------------------------------------
-- تقرير الجداول وحجمها وقديمها وحالتها
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.maintenance_report بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'maintenance_report'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.maintenance_report()
 RETURNS TABLE(table_name text, time_column text, total_mb numeric, row_count bigint, oldest_row timestamp with time zone, deletable_months integer, status text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  r          record;
  v_keep     int;
  v_rows     bigint;
  v_oldest   timestamptz;
  v_months   int;
  v_status   text;
begin
  select keep_months into v_keep from public.maintenance_config where id;
  v_keep := coalesce(v_keep, 3);

  for r in
    select t.table_name,
           coalesce(t.time_column, public.maintenance_time_column(t.table_name)) as tcol
    from public.maintenance_tables t
    order by t.table_name
  loop
    table_name := r.table_name;
    time_column := r.tcol;
    total_mb := round(pg_total_relation_size(to_regclass(format('public.%I', r.table_name))) / 1048576.0, 2);

    if r.tcol is null then
      row_count := null; oldest_row := null; deletable_months := null;
      status := 'no timestamp column - skipped';
      return next;
      continue;
    end if;

    execute format('select count(*), min(%1$I) from public.%2$I', r.tcol, r.table_name)
       into v_rows, v_oldest;

    execute format('select count(distinct date_trunc(''month'', %1$I)) from public.%2$I where %1$I < now() - make_interval(months => $1)',
                   r.tcol, r.table_name)
       into v_months
       using v_keep;

    row_count := v_rows;
    oldest_row := v_oldest;
    deletable_months := v_months;

    if public.maintenance_is_protected(r.table_name) then
      status := 'refused - protected name';
    elsif not (select t.enabled from public.maintenance_tables t where t.table_name = r.table_name) then
      status := 'paused';
    elsif coalesce(v_months, 0) = 0 then
      status := 'nothing old enough yet';
    else
      status := 'trimmable';
    end if;

    return next;
  end loop;
end
$function$;

revoke all on function public.maintenance_report() from public;
grant execute on function public.maintenance_report() to service_role;
-- ----------------------------------------------------------------------------
-- تجميع ساعات الأيام القديمة في صف واحد لكل يوم
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.rollup_old_hours بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['integer','boolean'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'rollup_old_hours'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.rollup_old_hours(p_keep_days integer DEFAULT 120, p_dry_run boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_keep     integer := greatest(coalesce(p_keep_days, 120), 7);
  v_cutoff   date := (now() at time zone 'utc')::date - v_keep;
  v_day      record;
  v_items    jsonb;
  v_expenses jsonb;
  v_returns  jsonb;
  v_latest   public.hourly_summaries;
  v_days     integer := 0;
  v_deleted  integer := 0;
  v_created  integer := 0;
begin
  -- التريجر بتاع الاشتراك بيتخطى عملية التجميع دي (مش رفع من فرع)
  perform set_config('egsoft.rollup', '1', true);

  for v_day in
    select h.branch_id, h.shop_id, h.business_date, count(*) as hour_rows
    from public.hourly_summaries h
    where h.business_date < v_cutoff
    group by h.branch_id, h.shop_id, h.business_date
    having count(*) > 1
    order by h.business_date, h.branch_id
  loop
    select * into v_latest
    from public.hourly_summaries h
    where h.branch_id = v_day.branch_id
      and h.business_date = v_day.business_date
    order by h.bucket_hour desc
    limit 1;

    -- الأصناف: تجميع بمعرّف المنتج، والاسم من أحدث ساعة، والصفوف اللي بلا معرّف
    -- بتفضل منفصلة (زي ما الموقع بيعرضها)
    select coalesce(jsonb_agg(jsonb_build_object(
             'product_id', t.product_id,
             'name', t.name,
             'category', t.category,
             'quantity', t.quantity,
             'revenue', t.revenue
           ) order by t.quantity desc), '[]'::jsonb)
    into v_items
    from (
      select raw.product_id,
             (array_agg(raw.name order by raw.bucket_hour desc))[1] as name,
             (array_agg(raw.category order by raw.bucket_hour desc))[1] as category,
             sum(raw.quantity) as quantity,
             sum(raw.revenue) as revenue
      from (
        select
          case when coalesce(item ->> 'product_id', '') <> '' then item ->> 'product_id'
               else 'anon:' || coalesce(item ->> 'name', '') || ':' || h.bucket_hour::text
          end as product_id,
          coalesce(item ->> 'name', '') as name,
          coalesce(item ->> 'category', '') as category,
          coalesce(nullif(item ->> 'quantity', '')::numeric, 0) as quantity,
          coalesce(nullif(item ->> 'revenue', '')::numeric, 0) as revenue,
          h.bucket_hour
        from public.hourly_summaries h
        cross join lateral jsonb_array_elements(case when jsonb_typeof(h.top_items) = 'array' then h.top_items else '[]'::jsonb end) item
        where h.branch_id = v_day.branch_id
          and h.business_date = v_day.business_date
      ) raw
      group by raw.product_id
    ) t;

    -- المصروفات: تجميع بالاسم
    select coalesce(jsonb_agg(jsonb_build_object('category', e.name, 'amount', e.amount) order by e.amount desc), '[]'::jsonb)
    into v_expenses
    from (
      select coalesce(item ->> 'name', item ->> 'category', 'مصروف') as name,
             sum(coalesce(nullif(item ->> 'amount', '')::numeric, 0)) as amount
      from public.hourly_summaries h
      cross join lateral jsonb_array_elements(case when jsonb_typeof(h.expenses) = 'array' then h.expenses else '[]'::jsonb end) item
      where h.branch_id = v_day.branch_id
        and h.business_date = v_day.business_date
      group by 1
    ) e;

    -- المرتجعات: بنجمعها زي ما هي (صغيرة)
    select coalesce(jsonb_agg(item), '[]'::jsonb)
    into v_returns
    from public.hourly_summaries h
    cross join lateral jsonb_array_elements(case when jsonb_typeof(h.returns_items) = 'array' then h.returns_items else '[]'::jsonb end) item
    where h.branch_id = v_day.branch_id
      and h.business_date = v_day.business_date;

    if p_dry_run then
      v_days := v_days + 1;
      v_deleted := v_deleted + v_day.hour_rows;
      continue;
    end if;

    -- بنمسح صف اليوم القديم لو موجود بالساعة 00:00 قبل الإدخال، عشان مايتعارضش
    delete from public.hourly_summaries h
    where h.branch_id = v_day.branch_id
      and h.bucket_hour = (v_day.business_date::timestamp at time zone 'UTC');

    insert into public.hourly_summaries (
      shop_id, branch_id, bucket_hour, business_date,
      sales_total, orders_count,
      cash_total, card_total, wallet_total,
      cancelled_orders, cancelled_amount, open_tables, running_delivery,
      top_items, expenses, expenses_total,
      returns_count, returns_amount, returns_items,
      collected_total, delivery_commissions_total,
      payload, updated_at
    )
    select
      v_day.shop_id, v_day.branch_id,
      (v_day.business_date::timestamp at time zone 'UTC'),
      v_day.business_date,
      coalesce(sum(h.sales_total), 0),
      coalesce(sum(h.orders_count), 0),
      coalesce(sum(h.cash_total), 0),
      coalesce(sum(h.card_total), 0),
      coalesce(sum(h.wallet_total), 0),
      coalesce(sum(h.cancelled_orders), 0),
      coalesce(sum(h.cancelled_amount), 0),
      coalesce(v_latest.open_tables, 0),
      coalesce(v_latest.running_delivery, 0),
      v_items, v_expenses,
      coalesce(sum(h.expenses_total), 0),
      coalesce(sum(h.returns_count), 0),
      coalesce(sum(h.returns_amount), 0),
      v_returns,
      coalesce(sum(h.collected_total), 0),
      coalesce(sum(h.delivery_commissions_total), 0),
      jsonb_build_object('payload_version', 3, 'rolled_up', true),
      now()
    from public.hourly_summaries h
    where h.branch_id = v_day.branch_id
      and h.business_date = v_day.business_date;

    delete from public.hourly_summaries h
    where h.branch_id = v_day.branch_id
      and h.business_date = v_day.business_date
      and h.bucket_hour <> (v_day.business_date::timestamp at time zone 'UTC');

    v_days := v_days + 1;
    v_created := v_created + 1;
    v_deleted := v_deleted + v_day.hour_rows - 1;
  end loop;

  return jsonb_build_object(
    'ok', true,
    'dry_run', p_dry_run,
    'keep_days', v_keep,
    'cutoff', v_cutoff,
    'days_rolled', v_days,
    'hour_rows_removed', v_deleted,
    'day_rows_written', v_created
  );
end;
$function$;

revoke all on function public.rollup_old_hours(p_keep_days integer, p_dry_run boolean) from public;
grant execute on function public.rollup_old_hours(p_keep_days integer, p_dry_run boolean) to service_role;
-- ----------------------------------------------------------------------------
-- التنظيف الدوري: بيحذف القديم لحد ما الحجم يرجع تحت الحد
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.run_storage_cleanup بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'run_storage_cleanup'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.run_storage_cleanup()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  cfg            record;
  v_limit        bigint;
  v_target       bigint;
  v_cutoff       timestamptz;
  v_phys         bigint;
  v_live         bigint;
  v_live_start   bigint;
  v_months       int := 0;
  v_rows_total   bigint := 0;
  v_rows_month   bigint;
  v_outcome      text;
  v_rec          record;
  v_month        date;
  v_month_end    timestamptz;
  v_rows         bigint;
  v_rows_before  bigint;
  v_tbl_before   bigint;
  v_tbl_after    bigint;
  v_live_trim_before bigint;
  v_why          text;
  v_err          text;
  v_skip         text[] := array[]::text[];
  v_exhausted    text[] := array[]::text[];
  v_found        boolean;
begin
  select * into cfg from public.maintenance_config where id;

  if cfg is null then
    return jsonb_build_object('ok', false, 'reason', 'maintenance_config has no row');
  end if;

  if not cfg.enabled then
    return jsonb_build_object('ok', true, 'enabled', false);
  end if;

  -- never queue behind the app: if a table is locked, skip it and try
  -- again tomorrow rather than blocking orders for minutes
  perform set_config('lock_timeout', '5s', true);

  v_limit  := cfg.size_limit_mb::bigint * 1024 * 1024;
  v_target := (v_limit * cfg.target_percent) / 100;
  v_cutoff := now() - make_interval(months => cfg.keep_months);

  -- keep the audit table itself small
  delete from public.maintenance_audit where run_at < now() - interval '180 days';

  v_phys       := pg_database_size(current_database());
  v_live       := public.maintenance_live_bytes();
  v_live_start := v_live;

  -- already under target: record that we looked, delete nothing
  if v_live <= v_target then
    insert into public.maintenance_audit
      (outcome, live_before_mb, live_after_mb, detail)
    values
      ('nothing_to_do', round(v_live / 1048576.0, 2), round(v_live / 1048576.0, 2),
       format('live data %s MB is under the %s MB target (%s MB limit x %s%%); nothing deleted',
              round(v_live / 1048576.0, 2), round(v_target / 1048576.0, 2),
              cfg.size_limit_mb, cfg.target_percent));

    return jsonb_build_object(
      'ok', true,
      'outcome', 'nothing_to_do',
      'live_mb', round(v_live / 1048576.0, 2),
      'target_mb', round(v_target / 1048576.0, 2),
      'physical_mb', round(v_phys / 1048576.0, 2),
      'months_trimmed', 0,
      'rows_deleted', 0);
  end if;

  -- ------------------------------------------------------------------
  -- Trim loop: oldest month of the largest allowed table, until the
  -- database is back under the target or the protected window is reached.
  -- ------------------------------------------------------------------
  v_outcome := 'target_reached';

  while v_live > v_target and v_months < cfg.max_months_per_run loop
    v_found := false;

    for v_rec in
      select t.table_name,
             coalesce(t.time_column, public.maintenance_time_column(t.table_name)) as tcol,
             pg_total_relation_size(to_regclass(format('public.%I', t.table_name))) as bytes
      from public.maintenance_tables t
      where t.enabled
        and t.table_name <> all (v_skip)
        and t.table_name <> all (v_exhausted)
        and to_regclass(format('public.%I', t.table_name)) is not null
      order by 3 desc
    loop
      -- guard 1: a time column we can order by
      if v_rec.tcol is null then
        insert into public.maintenance_audit (outcome, table_name, detail)
        values ('skipped', v_rec.table_name,
                'no timestamp column found; set maintenance_tables.time_column for this table');
        v_skip := v_skip || v_rec.table_name;
        continue;
      end if;

      -- guard 2: never a master-data / account table, even if whitelisted
      if public.maintenance_is_protected(v_rec.table_name) then
        insert into public.maintenance_audit (outcome, table_name, detail)
        values ('refused', v_rec.table_name,
                'table name matches the protected list (shops, branches, licences, owners, accounts, users, menus, products, settings, staff, devices)');
        v_skip := v_skip || v_rec.table_name;
        continue;
      end if;

      -- oldest month that still has rows older than the protected window
      begin
        execute format('select min(date_trunc(''month'', %1$I)) from public.%2$I where %1$I < $1',
                       v_rec.tcol, v_rec.table_name)
           into v_month
           using v_cutoff;
      exception when others then
        insert into public.maintenance_audit (outcome, table_name, detail)
        values ('skipped', v_rec.table_name,
                format('cannot read time column %I: %s', v_rec.tcol, sqlerrm));
        v_skip := v_skip || v_rec.table_name;
        continue;
      end;

      if v_month is null then
        v_exhausted := v_exhausted || v_rec.table_name;   -- nothing old enough here
        continue;
      end if;

      v_found := true;
      exit;
    end loop;

    if not v_found then
      v_outcome := 'protected_window';
      v_why := format('every allowed table now only holds data newer than %s (keep_months = %s)',
                      to_char(v_cutoff, 'YYYY-MM-DD'), cfg.keep_months);
      exit;
    end if;

    -- ---- delete this month, oldest rows first, in batches -----------
    v_month_end   := (v_month + interval '1 month')::timestamptz;
    v_rows_month  := 0;
    v_live_trim_before := v_live;
    v_err         := null;
    v_tbl_before  := public.maintenance_table_live_bytes('public', v_rec.table_name, null);

    execute format('select count(*) from public.%I', v_rec.table_name) into v_rows_before;

    loop
      v_rows := -1;
      begin
        execute format(
          'with victims as (
             select ctid from public.%1$I
             where %2$I >= $1 and %2$I < $2 and %2$I < $3
             order by %2$I
             limit $4
           )
           delete from public.%1$I t using victims v where t.ctid = v.ctid',
          v_rec.table_name, v_rec.tcol)
          using v_month::timestamptz, v_month_end, v_cutoff, cfg.batch_size;
        get diagnostics v_rows = row_count;
      exception when others then
        v_err  := sqlerrm;
        v_rows := -1;
      end;

      if v_rows < 0 then
        -- foreign keys or anything else: stop touching this table for this run
        v_skip := v_skip || v_rec.table_name;
        exit;
      end if;

      exit when v_rows = 0;
      v_rows_month := v_rows_month + v_rows;
    end loop;

    if v_rows_month = 0 then
      if v_err is not null then
        insert into public.maintenance_audit (outcome, table_name, month_start, detail)
        values ('skipped', v_rec.table_name, v_month,
                'delete failed, table left alone: ' || v_err);
        v_err := null;
      else
        -- nothing actually removed (raced with another delete): move on
        v_exhausted := v_exhausted || v_rec.table_name;
      end if;
      continue;
    end if;

    v_rows_total := v_rows_total + v_rows_month;

    -- refresh planner stats for the table we just cut down
    begin
      execute format('analyze public.%I', v_rec.table_name);
    exception when others then
      null;
    end;

    v_tbl_after := public.maintenance_table_live_bytes('public', v_rec.table_name, v_rows_before);
    v_live      := v_live - coalesce(v_tbl_before, 0) + coalesce(v_tbl_after, 0);
    v_months    := v_months + 1;

    insert into public.maintenance_audit
      (outcome, table_name, month_start, rows_deleted,
       live_before_mb, live_after_mb, detail)
    values
      ('trimmed', v_rec.table_name, v_month, v_rows_month,
       round(v_live_trim_before / 1048576.0, 2), round(v_live / 1048576.0, 2),
       format('deleted %s rows from %s (oldest month, oldest rows first); that table held %s MB before and %s MB after%s',
              v_rows_month, to_char(v_month, 'YYYY-MM'),
              round(v_tbl_before / 1048576.0, 2), round(v_tbl_after / 1048576.0, 2),
              case when v_err is not null then ' - stopped early: ' || v_err else '' end));

    v_err := null;
  end loop;

  if v_months >= cfg.max_months_per_run and v_live > v_target then
    v_outcome := 'month_cap';
  elsif v_live <= v_target then
    v_outcome := 'target_reached';
  elsif v_outcome is null then
    v_outcome := 'protected_window';
  end if;

  insert into public.maintenance_audit
    (outcome, rows_deleted, live_before_mb, live_after_mb, detail)
  values
    (v_outcome, v_rows_total,
     round(v_live_start / 1048576.0, 2), round(v_live / 1048576.0, 2),
     format('%s month(s) trimmed, %s rows, live %s MB -> %s MB (target %s MB, physical %s MB)%s',
            v_months, v_rows_total,
            round(v_live_start / 1048576.0, 2), round(v_live / 1048576.0, 2),
            round(v_target / 1048576.0, 2), round(v_phys / 1048576.0, 2),
            coalesce(' - ' || v_why, '')));

  return jsonb_build_object(
    'ok', true,
    'outcome', v_outcome,
    'months_trimmed', v_months,
    'rows_deleted', v_rows_total,
    'live_before_mb', round(v_live_start / 1048576.0, 2),
    'live_after_mb', round(v_live / 1048576.0, 2),
    'target_mb', round(v_target / 1048576.0, 2),
    'physical_mb', round(v_phys / 1048576.0, 2));
end
$function$;

revoke all on function public.run_storage_cleanup() from public;
grant execute on function public.run_storage_cleanup() to service_role;
commit;



-- ============================================================================
-- [17/36] egsoft-dashboard-current-functions.sql
-- النسخة الشغالة من الدوال اللي عرّفتها الملفات الأولى أقدم
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — توقيعات دوال الرفع زي ما هي شغالة
-- ملف تكميلي، بيتنفّذ بعد egsoft-dashboard-sync.sql (وبعد multitenant.sql
-- وschema.sql اللي فيهم النسخة القديمة من نفس الدوال).
-- آمن لو اتنفّذ أكتر من مرة.
--
-- ليه الملف ده موجود:
--   الدوال اللي التطبيق بيرفع بيها (الساعات والحضور وتسجيل الفرع وطلب الرفع)
--   اتضاف لها معامل الجهاز p_machine_id، وتسجيل الفرع بقى بياخد كود التنصيب
--   وحساب المالك. الملفات القديمة لسه بتعرّف النسخة القديمة، والفروق دي معناها
--   إن مشروع جديد يتعمل من المستودع يطلع بدوال التطبيق مابيعرفهاش.
--
--   الملف ده بيحط النسخة الشغالة بالظبط، وبيشيل التوقيع القديم لو موجود.
--   القيم الجديدة كلها ليها قيم افتراضية، فالتطبيق اللي مابيبعتهاش بيفضل شغال.
--
-- اتنقل من المشروع الشغال يوم 2026-12-28. أي تغيير هنا لازم يتنفّذ على المشروع
-- كمان، والعكس.
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- أعمدة الدوال الشغالة بتقراها والملفات القديمة مابتعملهاش
-- ----------------------------------------------------------------------------
alter table public.branches add column if not exists install_code text;
alter table public.branches add column if not exists install_code_created_at timestamptz;
alter table public.branches add column if not exists install_code_used_at timestamptz;
alter table public.shops add column if not exists require_install_code boolean not null default false;
alter table public.hourly_summaries add column if not exists collected_total numeric not null default 0;
alter table public.hourly_summaries add column if not exists delivery_commissions_total numeric not null default 0;



-- ----------------------------------------------------------------------------
-- branch_login
-- ----------------------------------------------------------------------------
-- نفس التوقيع، بس النسخة الشغالة: الملفات الأولى بتعرّف نسخة أقدم من غير حماية المحاولات.

-- حارس: نسخة واحدة بس من public.branch_login بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'branch_login'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.branch_login(p_code text, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch   public.branches;
  v_shop     public.shops;
  v_token    text;
  v_expires  timestamptz := now() + interval '12 hours';
  v_id       uuid;
  v_generic  text := 'كود الفرع أو كلمة السر غلط';
  v_ip       text := public.request_ip();
begin
  if coalesce(trim(p_code), '') = '' or coalesce(p_password, '') = '' then
    raise exception 'كود الفرع وكلمة السر مطلوبين' using errcode = '22023';
  end if;

  -- حد أقصى للمحاولات من نفس الجهاز، عشان محدش يقفل فرع حد تاني بالتخمين
  if not public.branch_login_allowed(v_ip) then
    return jsonb_build_object(
      'ok', false,
      'error', 'محاولات كتير من نفس الجهاز. استنى دقيقة وجرّب تاني.'
    );
  end if;
  perform public.branch_login_note(v_ip, upper(trim(p_code)));

  select * into v_branch
  from public.branches b
  where upper(coalesce(b.code, '')) = upper(trim(p_code))
  limit 1;

  -- الفشل بيرجع ok=false مش exception، عشان عدّاد المحاولات يتسجل فعلًا
  -- (لو رمينا exception بيتلغي التحديث كله مع المعاملة)
  if not found or v_branch.login_password_hash is null then
    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  if v_branch.login_locked_until is not null and v_branch.login_locked_until > now() then
    return jsonb_build_object(
      'ok', false,
      'error', 'محاولات كتير غلط. جرّب تاني بعد ربع ساعة.',
      'locked_until', v_branch.login_locked_until
    );
  end if;

  if extensions.crypt(p_password, v_branch.login_password_hash) <> v_branch.login_password_hash then
    update public.branches
       set login_failed_count = case
             when login_failed_count + 1 >= 5 then 0
             else login_failed_count + 1
           end,
           login_locked_until = case
             when login_failed_count + 1 >= 5 then now() + interval '15 minutes'
             else login_locked_until
           end
     where id = v_branch.id;

    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  select * into v_shop from public.shops s where s.id = v_branch.shop_id;

  update public.branches
     set login_failed_count = 0,
         login_locked_until = null
   where id = v_branch.id;

  v_token := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');

  insert into public.branch_sessions (branch_id, shop_id, token_hash, expires_at)
  values (
    v_branch.id,
    v_branch.shop_id,
    encode(extensions.digest(v_token, 'sha256'), 'hex'),
    v_expires
  )
  returning id into v_id;

  delete from public.branch_sessions
  where branch_id = v_branch.id
    and expires_at < now() - interval '7 days';

  return jsonb_build_object(
    'ok', true,
    'token', v_token,
    'expires_at', v_expires,
    'branch', jsonb_build_object(
      'id', v_branch.id,
      'name', v_branch.name,
      'code', v_branch.code,
      'currency', v_branch.currency,
      'timezone', v_branch.timezone
    ),
    'shop', jsonb_build_object('name', v_shop.name, 'code', v_shop.code)
  );
end;
$function$;

revoke all on function public.branch_login(p_code text, p_password text) from public;
grant execute on function public.branch_login(p_code text, p_password text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- claim_sync_request
-- ----------------------------------------------------------------------------
-- التوقيع القديم اللي الملفات الأولى كانت بتعرّفه (لو موجود على قاعدة قديمة).
drop function if exists public.claim_sync_request(uuid, text);

-- حارس: نسخة واحدة بس من public.claim_sync_request بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'claim_sync_request'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.claim_sync_request(p_branch_id uuid, p_ingest_key text, p_machine_id text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch  public.branches;
  v_request public.sync_requests;
  v_sub     jsonb;
  v_slug    text;
  v_device  jsonb;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  v_slug := public.ensure_menu_slug(v_branch.id);

  -- حالة الاشتراك بترجع مع نفس النداء اللي التطبيق بيعمله كل دقيقة،
  -- عشان التطبيق يعرضها من غير أي نداء زيادة
  select jsonb_build_object(
           'active', (c.expires_on >= (now() at time zone 'utc')::date),
           'expires_on', c.expires_on,
           'period_month', c.period_month,
           'branch_code', c.branch_code
         )
  into v_sub
  from public.subscription_codes c
  where upper(c.branch_code) = upper(coalesce(v_branch.code, ''))
    and c.revoked_at is null
  order by c.expires_on desc
  limit 1;

  v_sub := coalesce(v_sub, jsonb_build_object('active', false, 'expires_on', null, 'period_month', null, 'branch_code', v_branch.code));

  -- حالة الجهاز بترجع مع نفس النداء، عشان التطبيق يعرف يرفع ولا يستنى موافقة
  v_device := public.device_state(v_branch.id, p_machine_id);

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
      'last_seen_at', v_branch.last_seen_at,
      'subscription', v_sub,
      'menu_slug', v_slug,
      'menu_url', public.menu_url(v_slug),
      'device', v_device
    );
  end if;

  update public.sync_requests
     set claimed_at = now()
   where id = v_request.id;

  return jsonb_build_object(
    'requested', true,
    'request_id', v_request.id,
    'requested_at', v_request.requested_at,
    'server_time', now(),
    'subscription', v_sub,
    'menu_slug', v_slug,
    'menu_url', public.menu_url(v_slug),
    'device', v_device
  );
end;
$function$;

grant execute on function public.claim_sync_request(p_branch_id uuid, p_ingest_key text, p_machine_id text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- dashboard_login_branch
-- ----------------------------------------------------------------------------
-- نفس التوقيع، بس النسخة الشغالة: الملفات الأولى بتعرّف نسخة أقدم من غير حماية المحاولات.

-- حارس: نسخة واحدة بس من public.dashboard_login_branch بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_login_branch'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.dashboard_login_branch(p_code text, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch  public.branches;
  v_shop    public.shops;
  v_token   text;
  v_id      uuid;
  v_expires timestamptz := now() + interval '12 hours';
  v_generic text := 'كود الفرع أو كلمة السر غلط';
  v_ip_until timestamptz;
  v_key     text;
begin
  if coalesce(btrim(p_code), '') = '' or coalesce(p_password, '') = '' then
    raise exception 'كود الفرع وكلمة السر مطلوبين' using errcode = '22023';
  end if;

  v_key := upper(btrim(p_code));

  v_ip_until := public.dashboard_ip_blocked_until('branch', v_key);
  if v_ip_until is not null then
    return jsonb_build_object('ok', false, 'error', 'محاولات كتير غلط من الجهاز ده. جرّب تاني بعد شوية.', 'retry_after', v_ip_until);
  end if;

  select * into v_branch from public.branches b where upper(btrim(b.code)) = v_key;

  if not found or v_branch.login_password_hash is null then
    perform public.dashboard_note_failure('branch', v_key);
    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  if v_branch.login_locked_until is not null and v_branch.login_locked_until > now() then
    return jsonb_build_object('ok', false, 'error', 'محاولات كتير غلط على الفرع ده. جرّب تاني بعد شوية.', 'locked_until', v_branch.login_locked_until);
  end if;

  if not public.dashboard_password_ok(p_password, v_branch.login_password_hash) then
    perform public.dashboard_note_failure('branch', v_key);
    update public.branches
       set login_failed_count = case when login_failed_count + 1 >= 100 then 0 else login_failed_count + 1 end,
           login_locked_until = case when login_failed_count + 1 >= 100 then now() + interval '30 minutes' else login_locked_until end
     where id = v_branch.id;
    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  perform public.dashboard_clear_failures('branch', v_key);

  select * into v_shop from public.shops s where s.id = v_branch.shop_id;

  update public.branches
     set login_failed_count = 0,
         login_locked_until = null
   where id = v_branch.id;

  v_token := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');

  insert into public.branch_sessions (branch_id, shop_id, token_hash, expires_at)
  values (v_branch.id, v_branch.shop_id, encode(extensions.digest(v_token, 'sha256'), 'hex'), v_expires)
  returning id into v_id;

  delete from public.branch_sessions
  where branch_id = v_branch.id and expires_at < now() - interval '7 days';

  return jsonb_build_object(
    'ok', true,
    'token', v_token,
    'expires_at', v_expires,
    'branch', jsonb_build_object(
      'id', v_branch.id,
      'name', v_branch.name,
      'code', v_branch.code,
      'currency', v_branch.currency,
      'timezone', v_branch.timezone
    ),
    'shop', jsonb_build_object('name', v_shop.name, 'code', v_shop.code)
  );
end;
$function$;

revoke all on function public.dashboard_login_branch(p_code text, p_password text) from public;
grant execute on function public.dashboard_login_branch(p_code text, p_password text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- dashboard_login_owner
-- ----------------------------------------------------------------------------
-- نفس التوقيع، بس النسخة الشغالة: الملفات الأولى بتعرّف نسخة أقدم من غير حماية المحاولات.

-- حارس: نسخة واحدة بس من public.dashboard_login_owner بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_login_owner'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.dashboard_login_owner(p_username text, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_account public.owner_accounts;
  v_token   text;
  v_expires timestamptz := now() + interval '12 hours';
  v_generic text := 'اسم المستخدم أو كلمة السر غلط';
  v_branches integer;
  v_ip_until timestamptz;
  v_key text;
begin
  if coalesce(btrim(p_username), '') = '' or coalesce(p_password, '') = '' then
    raise exception 'اسم المستخدم وكلمة السر مطلوبين' using errcode = '22023';
  end if;

  v_key := lower(btrim(p_username));

  -- محاولات كتير من نفس العنوان: بنرفض قبل أي فحص تاني.
  v_ip_until := public.dashboard_ip_blocked_until('owner', v_key);
  if v_ip_until is not null then
    return jsonb_build_object(
      'ok', false,
      'error', 'محاولات كتير غلط من الجهاز ده. جرّب تاني بعد شوية.',
      'retry_after', v_ip_until
    );
  end if;

  select * into v_account
  from public.owner_accounts a
  where a.username_key = v_key;

  if not found then
    perform public.dashboard_note_failure('owner', v_key);
    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  if v_account.password_hash is null then
    return jsonb_build_object(
      'ok', false,
      'error', 'الحساب ده لسه ما اتظبطتلوش كلمة سر. افتح إعدادات الجهاز الرئيسي في الفرع، وفي «حساب المالك على الموقع» اكتب اسم المستخدم ده وكلمة السر.'
    );
  end if;

  -- قفل الحساب آخر حل: بيتفعّل بس بعد محاولات كتير من عناوين مختلفة،
  -- وعددها أكبر بكتير من أي حد بيكتب باسوره غلط.
  if v_account.locked_until is not null and v_account.locked_until > now() then
    return jsonb_build_object(
      'ok', false,
      'error', 'محاولات كتير غلط على الحساب ده. جرّب تاني بعد شوية.',
      'locked_until', v_account.locked_until
    );
  end if;

  if not public.dashboard_password_ok(p_password, v_account.password_hash) then
    perform public.dashboard_note_failure('owner', v_key);
    update public.owner_accounts
       set failed_count = case when failed_count + 1 >= 100 then 0 else failed_count + 1 end,
           locked_until = case when failed_count + 1 >= 100 then now() + interval '30 minutes' else locked_until end
     where id = v_account.id;
    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  perform public.dashboard_clear_failures('owner', v_key);

  update public.owner_accounts
     set failed_count = 0,
         locked_until = null,
         last_login_at = now()
   where id = v_account.id;

  v_token := public.dashboard_new_token();

  insert into public.dashboard_sessions (kind, owner_account_id, token_hash, expires_at)
  values ('owner', v_account.id, encode(extensions.digest(v_token, 'sha256'), 'hex'), v_expires);

  delete from public.dashboard_sessions
  where owner_account_id = v_account.id
    and expires_at < now() - interval '7 days';

  select count(*) into v_branches
  from public.branches b
  where lower(btrim(coalesce(b.owner_username, ''))) = v_account.username_key;

  return jsonb_build_object(
    'ok', true,
    'kind', 'owner',
    'token', v_token,
    'expires_at', v_expires,
    'username', v_account.username,
    'branches', v_branches
  );
end;
$function$;

revoke all on function public.dashboard_login_owner(p_username text, p_password text) from public;
grant execute on function public.dashboard_login_owner(p_username text, p_password text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- ingest_attendance
-- ----------------------------------------------------------------------------
-- التوقيع القديم اللي الملفات الأولى كانت بتعرّفه (لو موجود على قاعدة قديمة).
drop function if exists public.ingest_attendance(uuid, text, date, jsonb, jsonb);

-- حارس: نسخة واحدة بس من public.ingest_attendance بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','date','jsonb','jsonb','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'ingest_attendance'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.ingest_attendance(p_branch_id uuid, p_ingest_key text, p_work_date date, p_staff jsonb, p_attendance jsonb, p_machine_id text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch   public.branches;
  v_date     date := coalesce(p_work_date, (now() at time zone 'Africa/Cairo')::date);
  v_row      jsonb;
  v_ext      text;
  v_staff_id uuid;
  v_saved    integer := 0;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  -- 1) تسجيل الموظفين (لو مش موجودين)
  for v_row in select * from jsonb_array_elements(coalesce(p_staff, '[]'::jsonb))
  loop
    v_ext := coalesce(v_row ->> 'external_id', v_row ->> 'id', v_row ->> 'name');
    continue when coalesce(v_ext, '') = '';

    insert into public.staff (shop_id, branch_id, name, role, is_active)
    select v_branch.shop_id, v_branch.id, coalesce(v_row ->> 'name', 'موظف'), v_row ->> 'role', true
    where not exists (
      select 1 from public.staff st
      where st.shop_id = v_branch.shop_id
        and st.branch_id = v_branch.id
        and st.name = coalesce(v_row ->> 'name', 'موظف')
    );
  end loop;

  -- 2) تسجيل الحضور
  for v_row in select * from jsonb_array_elements(coalesce(p_attendance, '[]'::jsonb))
  loop
    select st.id into v_staff_id
    from public.staff st
    where st.shop_id = v_branch.shop_id
      and st.branch_id = v_branch.id
      and st.name = coalesce(v_row ->> 'name', '')
    limit 1;

    continue when v_staff_id is null;

    insert into public.attendance as a (
      shop_id, branch_id, staff_id, work_date,
      check_in_at, check_out_at, status, late_minutes, updated_at
    )
    values (
      v_branch.shop_id, v_branch.id, v_staff_id, v_date,
      nullif(v_row ->> 'check_in_at', '')::timestamptz,
      nullif(v_row ->> 'check_out_at', '')::timestamptz,
      coalesce(nullif(v_row ->> 'status', ''), 'present'),
      coalesce(nullif(v_row ->> 'late_minutes', '')::integer, 0),
      now()
    )
    on conflict (staff_id, work_date) do update set
      check_in_at  = excluded.check_in_at,
      check_out_at = excluded.check_out_at,
      status       = excluded.status,
      late_minutes = excluded.late_minutes,
      updated_at   = now();

    v_saved := v_saved + 1;
  end loop;

  update public.branches set last_seen_at = now() where id = v_branch.id;

  return jsonb_build_object('ok', true, 'work_date', v_date, 'rows', v_saved);
end;
$function$;

grant execute on function public.ingest_attendance(p_branch_id uuid, p_ingest_key text, p_work_date date, p_staff jsonb, p_attendance jsonb, p_machine_id text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- ingest_hourly_summary
-- ----------------------------------------------------------------------------
-- التوقيع القديم اللي الملفات الأولى كانت بتعرّفه (لو موجود على قاعدة قديمة).
drop function if exists public.ingest_hourly_summary(uuid, text, timestamptz, jsonb);

-- حارس: نسخة واحدة بس من public.ingest_hourly_summary بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','timestamp with time zone','jsonb','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'ingest_hourly_summary'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.ingest_hourly_summary(p_branch_id uuid, p_ingest_key text, p_bucket_hour timestamp with time zone, p_payload jsonb, p_machine_id text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  v_discounts_total numeric(14, 2);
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

  perform public.assert_branch_device(v_branch.id, p_machine_id);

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

  -- إجمالي الخصومات: null يعني الفرع ما بعتش الرقم، وده مش صفر
  v_discounts_total := nullif(v_payload ->> 'discounts_total', '')::numeric;

  v_date := coalesce(
    nullif(v_payload ->> 'business_date', '')::date,
    (coalesce(p_bucket_hour, now()) at time zone v_branch.timezone)::date
  );

  insert into public.hourly_summaries as s (
    shop_id, branch_id, bucket_hour, business_date,
    sales_total, orders_count,
    cash_total, card_total, wallet_total,
    cancelled_orders, cancelled_amount, open_tables, running_delivery,
    top_items, expenses, expenses_total, discounts_total,
    returns_count, returns_amount, returns_items,
    collected_total, delivery_commissions_total,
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
    v_top_items, v_expenses, v_expenses_total, v_discounts_total,
    v_returns_count, v_returns_amount, v_returns,
    coalesce(nullif(v_payload ->> 'collected_total', '')::numeric, 0),
    coalesce(nullif(v_payload ->> 'delivery_commissions_total', '')::numeric, 0),
    -- بدل ما نخزّن نسخة كاملة من الرفع (كانت نص حجم الصف)، بنحفظ حاجة صغيرة للفحص بس
    jsonb_build_object('currency', v_currency, 'business_date', v_date, 'payload_version', 2),
    now()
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
    discounts_total  = coalesce(excluded.discounts_total, s.discounts_total),
    returns_count    = excluded.returns_count,
    returns_amount   = excluded.returns_amount,
    returns_items    = excluded.returns_items,
    collected_total  = excluded.collected_total,
    delivery_commissions_total = excluded.delivery_commissions_total,
    payload          = excluded.payload,
    updated_at       = now()
  returning s.id into v_id;

  update public.branches
     set last_seen_at = now(),
         owner_username = coalesce(lower(nullif(trim(v_payload->>'owner_username'), '')), owner_username),
         owner_new_account = coalesce((v_payload->>'owner_new_account')::boolean, owner_new_account)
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
$function$;

revoke all on function public.ingest_hourly_summary(p_branch_id uuid, p_ingest_key text, p_bucket_hour timestamp with time zone, p_payload jsonb, p_machine_id text) from public;
grant execute on function public.ingest_hourly_summary(p_branch_id uuid, p_ingest_key text, p_bucket_hour timestamp with time zone, p_payload jsonb, p_machine_id text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- register_branch
-- ----------------------------------------------------------------------------
-- التوقيع القديم اللي الملفات الأولى كانت بتعرّفه (لو موجود على قاعدة قديمة).
drop function if exists public.register_branch(text, text, text, text, text);

-- حارس: نسخة واحدة بس من public.register_branch بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text','text','text','text','text','text','boolean'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'register_branch'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.register_branch(p_shop_code text, p_branch_name text, p_branch_code text DEFAULT NULL::text, p_currency text DEFAULT 'EGP'::text, p_timezone text DEFAULT 'Africa/Cairo'::text, p_install_code text DEFAULT NULL::text, p_owner_username text DEFAULT NULL::text, p_owner_new_account boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_shop    public.shops;
  v_branch  public.branches;
  v_cur     text := upper(coalesce(nullif(trim(p_currency), ''), 'EGP'));
  v_code    text := upper(nullif(trim(coalesce(p_branch_code, '')), ''));
  v_name    text := trim(coalesce(p_branch_name, ''));
  v_install text := upper(nullif(trim(coalesce(p_install_code, '')), ''));
  v_owner   text := lower(nullif(trim(coalesce(p_owner_username, '')), ''));
  v_matched text;
  v_slug    text;
begin
  if coalesce(trim(p_shop_code), '') = '' then
    raise exception 'كود المتجر مطلوب';
  end if;
  if v_name = '' and v_code is null then
    raise exception 'اسم الفرع أو كود الفرع مطلوب';
  end if;
  if v_cur not in ('EGP', 'SAR') then
    raise exception 'العملة لازم تكون EGP أو SAR';
  end if;

  select * into v_shop from public.shops s where upper(s.code) = upper(trim(p_shop_code));
  if not found then
    raise exception 'كود المتجر غلط' using errcode = '22023';
  end if;

  -- 1) الفرع بكوده جوّه نفس المتجر
  if v_code is not null then
    select * into v_branch
    from public.branches b
    where b.shop_id = v_shop.id and upper(coalesce(b.code, '')) = v_code
    limit 1;

    if found then
      v_matched := 'code';
    else
      select * into v_branch
      from public.branches b
      where upper(coalesce(b.code, '')) = v_code and b.shop_id <> v_shop.id
      limit 1;

      if found then
        return jsonb_build_object(
          'ok', false,
          'error', 'كود الفرع ده مستخدم في متجر تاني. غيّر كود الفرع من إعدادات التطبيق لرقم أو حروف تانية.',
          'code', v_code
        );
      end if;
    end if;
  end if;

  -- 2) الاسم كحل تاني
  if v_matched is null and v_name <> '' then
    select * into v_branch
    from public.branches b
    where b.shop_id = v_shop.id and b.name = v_name
    limit 1;

    if found then
      v_matched := 'name';
    end if;
  end if;

  if v_matched is not null then
    -- المتجر بيطلب كود تنصيب؟
    if v_shop.require_install_code then
      if v_branch.install_code is null then
        return jsonb_build_object(
          'ok', false,
          'error', 'الفرع ده محتاج كود تنصيب. صاحب النظام يعمل كود جديد من لوحة المالك ويبعتهولك.'
        );
      end if;

      if v_branch.install_code_used_at is not null then
        return jsonb_build_object(
          'ok', false,
          'error', 'كود التنصيب بتاع الفرع ده اتستخدم قبل كده. لو بتنصب من جديد، اطلب كود تنصيب جديد من صاحب النظام.'
        );
      end if;

      if v_install is null then
        return jsonb_build_object(
          'ok', false,
          'error', 'اكتب كود التنصيب اللي صاحب النظام بعتهولك.'
        );
      end if;

      if upper(v_branch.install_code) <> v_install then
        return jsonb_build_object(
          'ok', false,
          'error', 'كود التنصيب غلط. راجع الكود مع صاحب النظام.'
        );
      end if;

      update public.branches
         set install_code_used_at = now(),
             owner_username = coalesce(v_owner, owner_username),
             owner_new_account = coalesce(p_owner_new_account, owner_new_account)
       where id = v_branch.id
       returning * into v_branch;
    end if;

    if v_owner is not null then
      update public.branches
         set owner_username = v_owner,
             owner_new_account = coalesce(p_owner_new_account, owner_new_account)
       where id = v_branch.id
       returning * into v_branch;
    end if;

    v_slug := public.ensure_menu_slug(v_branch.id);

    return jsonb_build_object(
      'ok', true,
      'shop_id', v_shop.id,
      'shop_code', v_shop.code,
      'branch_id', v_branch.id,
      'branch_name', v_branch.name,
      'branch_code', v_branch.code,
      'menu_slug', v_slug,
      'menu_url', public.menu_url(v_slug),
      'code_sent', v_code,
      'matched_by', v_matched,
      'install_code_required', v_shop.require_install_code,
      'install_code_used', v_shop.require_install_code,
      'currency', v_branch.currency,
      'ingest_key', v_branch.ingest_key,
      'existing', true
    );
  end if;

  -- 3) مفيش فرع مطابق: الإنشاء مسموح بس لو المتجر مش بيطلب كود تنصيب
  if v_shop.require_install_code then
    return jsonb_build_object(
      'ok', false,
      'error', 'الفرع ده مش متسجل. صاحب النظام لازم يعمله من لوحة المالك ويبعتلك كود التنصيب.'
    );
  end if;

  insert into public.branches (shop_id, name, code, currency, timezone, owner_username, owner_new_account)
  values (
    v_shop.id,
    coalesce(nullif(v_name, ''), 'فرع ' || v_code),
    v_code,
    v_cur,
    coalesce(nullif(trim(p_timezone), ''), 'Africa/Cairo'),
    v_owner,
    coalesce(p_owner_new_account, false)
  )
  returning * into v_branch;

  v_slug := public.ensure_menu_slug(v_branch.id);

  return jsonb_build_object(
    'ok', true,
    'shop_id', v_shop.id,
    'shop_code', v_shop.code,
    'branch_id', v_branch.id,
    'branch_name', v_branch.name,
    'branch_code', v_branch.code,
    'menu_slug', v_slug,
    'menu_url', public.menu_url(v_slug),
    'code_sent', v_code,
    'matched_by', 'created',
    'install_code_required', false,
    'install_code_used', false,
    'currency', v_branch.currency,
    'ingest_key', v_branch.ingest_key,
    'existing', false
  );
end;
$function$;

revoke all on function public.register_branch(p_shop_code text, p_branch_name text, p_branch_code text, p_currency text, p_timezone text, p_install_code text, p_owner_username text, p_owner_new_account boolean) from public;
grant execute on function public.register_branch(p_shop_code text, p_branch_name text, p_branch_code text, p_currency text, p_timezone text, p_install_code text, p_owner_username text, p_owner_new_account boolean) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- request_branch_sync
-- ----------------------------------------------------------------------------
-- نفس التوقيع، بس النسخة الشغالة: الملفات الأولى بتعرّف نسخة أقدم من غير حماية المحاولات.

-- حارس: نسخة واحدة بس من public.request_branch_sync بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'request_branch_sync'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.request_branch_sync(p_branch_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid      uuid := auth.uid();
  v_branch   public.branches;
  v_existing public.sync_requests;
  v_new      public.sync_requests;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;

  -- الفرع بتاع المالك لو هو مربوط بحسابه، أو تابع لمتجر مملوك ليه
  select b.* into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.id in (select public.current_owner_branch_ids());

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
$function$;

revoke all on function public.request_branch_sync(p_branch_id uuid) from public;
grant execute on function public.request_branch_sync(p_branch_id uuid) to authenticated, service_role;

commit;



-- ============================================================================
-- [18/36] egsoft-dashboard-owner-signup.sql
-- حساب المالك: تسجيل، كود المطعم، ربط الفروع، أول مطعم من التطبيق
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — حساب المالك: التسجيل، كود المطعم، استرجاع كلمة السر
-- ملف تكميلي آمن لو اتنفّذ أكتر من مرة.
--
-- الفكرة:
--   - كل مطعم ليه كود واحد ثابت (shops.code) — ده «كود المطعم».
--   - كل فرع ليه كود فرعي تحته (branches.code)، بيتكتب وقت التسطيب.
--   - المالك بيعمل حساب على الموقع: اسم، موبايل، اسم مستخدم، كلمة سر، إيميل.
--     الإيميل هو حساب Supabase Auth، ومنه بيتبعت كود استرجاع كلمة السر.
--   - المالك بيدخل بكود المطعم أو اسم المستخدم أو الإيميل، والجلسة بتفتح كل
--     فروع المطعم، مش الفروع اللي بنفس اسم المستخدم بس.
--   - بعد التسجيل الموقع بيسأله: عندك فروع تانية؟ يكتب كود المطعم فتظهر كل
--     فروعه على حسابه. ولو معندوش، بيربط بعدين من «المزيد».
--
-- اللي بيضيفه:
--   1) owner_accounts.user_id (ربط حساب الموقع بحساب Supabase Auth)
--   2) ترحيل: كل متجر ليه مالك -> حساب مالك بنفس الإيميل ونفس كلمة السر
--   3) owner_register / owner_sync_password
--   4) link_account_to_shop + owner_link_restaurant + dashboard_link_restaurant
--   5) dashboard_login_owner بيقبل اسم المستخدم أو الإيميل أو كود المطعم
--   6) dashboard_session_branch_ids بيفتح فروع المطعم كلها
--   7) dashboard_restaurant (كود المطعم وفروعه، لشاشة «المزيد»)
--   8) register_new_restaurant لتطبيق الفرع عند أول تشغيل (أول مطعم)
--   9) shops.device_ref — مفتاح تكرار عشان إعادة المحاولة ما تعملش مطعمين
--
-- القواعد اللي بيعتمد عليها:
--   - كود المطعم وكود الفرع مابيتغيّروش بعد الإنشاء. الكود الملزوق أو المكتوب
--     في ورقة ما بيتبدلش.
--   - كلمة السر مصدرها واحد: auth.users. حساب الموقع بينسخ بصمتها، فالدخول
--     بالإيميل والدخول باسم المستخدم أو بكود المطعم بيفضلوا نفس كلمة السر.
--   - الجلسة بتاعة الموقع هي اللي بتحكم القراءة، مش حساب Auth.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1) ربط حساب الموقع بحساب Supabase Auth
-- ----------------------------------------------------------------------------
alter table public.owner_accounts
  add column if not exists user_id uuid references auth.users (id) on delete cascade;

create unique index if not exists owner_accounts_user_unique
  on public.owner_accounts (user_id) where user_id is not null;

-- مفتاح تكرار لإنشاء المطعم من التطبيق: نفس الجهاز بيعيد المحاولة بنفس المفتاح
alter table public.shops add column if not exists device_ref text;

create unique index if not exists shops_device_ref_unique
  on public.shops (device_ref) where device_ref is not null;

-- ----------------------------------------------------------------------------
-- 2) ترحيل الحسابات الموجودة
--    كل متجر ليه مالك: اسم المستخدم = إيميله، وكلمة السر = نفس بصمة Auth،
--    فكلمة السر الحالية بتفضل شغالة زي ما هي.
-- ----------------------------------------------------------------------------
insert into public.owner_accounts (username, username_key, password_hash, shop_id, user_id)
select btrim(u.email),
       lower(btrim(u.email)),
       u.encrypted_password,
       s.id,
       u.id
from public.shops s
join auth.users u on u.id = s.owner_id
where coalesce(btrim(u.email), '') <> ''
on conflict do nothing;

-- حساب موجود بالفعل بنفس الاسم: بنربطه بمالك المتجر بدل ما نعمل حساب تاني
update public.owner_accounts a
   set user_id = u.id,
       shop_id = coalesce(a.shop_id, s.id),
       updated_at = now()
  from public.shops s
  join auth.users u on u.id = s.owner_id
 where a.user_id is null
   and a.username_key = lower(btrim(u.email));

-- ----------------------------------------------------------------------------
-- 3) تسجيل المالك بعد إنشاء حساب Auth
--    كلمة السر مش بتوصل هنا: بناخد بصمة Auth نفسها، فمفيش كلمتين سر.
--    p_password بتستخدم في حالة واحدة: استلام اسم مستخدم قديم اتعمل من جهاز
--    الفرع، عشان نعرف إن اللي بيسجل هو صاحبه.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.owner_register بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'owner_register'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.owner_register(
  p_full_name text,
  p_mobile    text,
  p_username  text,
  p_password  text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := auth.uid();
  v_email   text;
  v_hash    text;
  v_name    text := btrim(coalesce(p_username, ''));
  v_key     text;
  v_account public.owner_accounts;
  v_shop    public.shops;
  v_taken   public.owner_accounts;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول' using errcode = '28000';
  end if;

  if length(v_name) < 3 then
    return jsonb_build_object('ok', false, 'error', 'اسم المستخدم لازم 3 حروف على الأقل');
  end if;

  if v_name !~ '^[A-Za-z0-9._@-]+$' then
    return jsonb_build_object('ok', false, 'error', 'اسم المستخدم بحروف إنجليزي وأرقام بس، من غير مسافات');
  end if;

  v_key := lower(v_name);

  select u.email, u.encrypted_password
    into v_email, v_hash
  from auth.users u
  where u.id = v_uid;

  if coalesce(btrim(v_email), '') = '' then
    raise exception 'الحساب ده مش عليه إيميل' using errcode = '22023';
  end if;

  select * into v_shop from public.shops s where s.owner_id = v_uid limit 1;

  select * into v_account from public.owner_accounts a where a.user_id = v_uid;

  if found then
    if v_account.username_key <> v_key then
      select * into v_taken
      from public.owner_accounts a
      where a.username_key = v_key and a.id <> v_account.id;

      if found then
        return jsonb_build_object('ok', false, 'error', 'اسم المستخدم ده محجوز. اختار اسم تاني.');
      end if;
    end if;

    update public.owner_accounts
       set username = v_name,
           username_key = v_key,
           password_hash = coalesce(v_hash, password_hash),
           shop_id = coalesce(shop_id, v_shop.id),
           updated_at = now()
     where id = v_account.id
     returning * into v_account;
  else
    select * into v_taken from public.owner_accounts a where a.username_key = v_key;

    if found then
      if v_taken.user_id is not null then
        return jsonb_build_object('ok', false, 'error', 'اسم المستخدم ده مربوط بحساب تاني. اختار اسم تاني.');
      end if;

      if v_taken.password_hash is not null
         and (coalesce(p_password, '') = ''
              or extensions.crypt(p_password, v_taken.password_hash) <> v_taken.password_hash) then
        return jsonb_build_object(
          'ok', false,
          'error', 'اسم المستخدم ده مستخدم بالفعل. لو هو حسابك، اكتب كلمة السر القديمة بتاعته؛ غير كده اختار اسم تاني.'
        );
      end if;

      update public.owner_accounts
         set user_id = v_uid,
             password_hash = coalesce(v_hash, v_taken.password_hash),
             shop_id = coalesce(v_taken.shop_id, v_shop.id),
             failed_count = 0,
             locked_until = null,
             updated_at = now()
       where id = v_taken.id
       returning * into v_account;
    else
      insert into public.owner_accounts (username, username_key, password_hash, shop_id, user_id)
      values (v_name, v_key, v_hash, v_shop.id, v_uid)
      returning * into v_account;
    end if;
  end if;

  insert into public.owner_profiles (user_id, full_name, mobile)
  values (
    v_uid,
    nullif(btrim(coalesce(p_full_name, '')), ''),
    nullif(btrim(coalesce(p_mobile, '')), '')
  )
  on conflict (user_id) do update
     set full_name = coalesce(excluded.full_name, public.owner_profiles.full_name),
         mobile = coalesce(excluded.mobile, public.owner_profiles.mobile),
         updated_at = now();

  return jsonb_build_object(
    'ok', true,
    'username', v_account.username,
    'email', v_email,
    'has_shop', v_account.shop_id is not null,
    'shop_id', v_account.shop_id,
    'shop_name', v_shop.name,
    'shop_code', v_shop.code
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 4) بعد تغيير كلمة السر من الإيميل: بصمة Auth بتتنسخ على حساب الموقع
--    عشان الدخول باسم المستخدم أو بكود المطعم يفضل شغال بنفس الكلمة الجديدة.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.owner_sync_password بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'owner_sync_password'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.owner_sync_password()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid  uuid := auth.uid();
  v_hash text;
  v_rows integer;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول' using errcode = '28000';
  end if;

  select u.encrypted_password into v_hash from auth.users u where u.id = v_uid;

  if v_hash is null then
    return jsonb_build_object('ok', false, 'error', 'مفيش كلمة سر على الحساب ده');
  end if;

  update public.owner_accounts a
     set password_hash = v_hash,
         failed_count = 0,
         locked_until = null,
         updated_at = now()
   where a.user_id = v_uid;

  get diagnostics v_rows = row_count;

  return jsonb_build_object('ok', true, 'accounts', v_rows);
end;
$$;

-- ----------------------------------------------------------------------------
-- 5) ربط الحساب بمطعم بكود المطعم
--    الدالة الداخلية بتشتغل على حساب واحد بعينه، والاتنين اللي تحت بيوصلولها
--    إما بحساب Auth (بعد التسجيل) أو بجلسة الموقع (من «المزيد»).
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.link_account_to_shop بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'link_account_to_shop'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.link_account_to_shop(
  p_account_id uuid,
  p_code       text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account public.owner_accounts;
  v_shop    public.shops;
  v_branch  public.branches;
  v_other   uuid;
begin
  if p_account_id is null then
    return jsonb_build_object('ok', false, 'error', 'مفيش حساب');
  end if;

  if coalesce(btrim(p_code), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'اكتب كود المطعم');
  end if;

  select * into v_account from public.owner_accounts a where a.id = p_account_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'الحساب مش موجود');
  end if;

  -- كود المطعم الأول، وبعده كود أي فرع تحته (لو اللي معاه كود الفرع الرئيسي)
  select * into v_shop
  from public.shops s
  where upper(btrim(s.code)) = upper(btrim(p_code))
  limit 1;

  if not found then
    select b.* into v_branch
    from public.branches b
    where upper(coalesce(b.code, '')) = upper(btrim(p_code))
    limit 1;

    if found then
      select * into v_shop from public.shops s where s.id = v_branch.shop_id;
    end if;
  end if;

  if v_shop.id is null then
    return jsonb_build_object(
      'ok', false,
      'error', 'الكود ده مش كود مطعم ولا كود فرع. راجع الكود اللي ظهر في شاشة التسطيب.'
    );
  end if;

  if v_shop.owner_id is not null and v_shop.owner_id is distinct from v_account.user_id then
    return jsonb_build_object('ok', false, 'error', 'المطعم ده مربوط بحساب تاني.');
  end if;

  if v_account.shop_id is not null and v_account.shop_id <> v_shop.id then
    return jsonb_build_object('ok', false, 'error', 'حسابك مربوط بمطعم تاني بالفعل.');
  end if;

  if v_account.user_id is not null then
    select s.id into v_other
    from public.shops s
    where s.owner_id = v_account.user_id and s.id <> v_shop.id
    limit 1;

    if v_other is not null then
      return jsonb_build_object('ok', false, 'error', 'حسابك مربوط بمطعم تاني بالفعل.');
    end if;
  end if;

  update public.shops
     set owner_id = coalesce(v_account.user_id, owner_id),
         owner_email = coalesce(
           owner_email,
           (select u.email from auth.users u where u.id = v_account.user_id)
         )
   where id = v_shop.id
   returning * into v_shop;

  update public.owner_accounts
     set shop_id = v_shop.id,
         updated_at = now()
   where id = v_account.id;

  if v_account.user_id is not null then
    update public.branches b
       set owner_id = v_account.user_id
     where b.shop_id = v_shop.id
       and b.owner_id is null;
  end if;

  return jsonb_build_object(
    'ok', true,
    'shop_id', v_shop.id,
    'shop_name', v_shop.name,
    'shop_code', v_shop.code,
    'branches', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', b.id,
            'name', b.name,
            'code', b.code,
            'currency', b.currency,
            'last_seen_at', b.last_seen_at
          )
          order by b.created_at
        ),
        '[]'::jsonb
      )
      from public.branches b
      where b.shop_id = v_shop.id
    )
  );
end;
$$;

-- حارس: نسخة واحدة بس من public.owner_link_restaurant بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'owner_link_restaurant'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.owner_link_restaurant(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := auth.uid();
  v_account public.owner_accounts;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول' using errcode = '28000';
  end if;

  select * into v_account from public.owner_accounts a where a.user_id = v_uid;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'اعمل حسابك الأول، وبعدها اربط المطعم.');
  end if;

  return public.link_account_to_shop(v_account.id, p_code);
end;
$$;

-- حارس: نسخة واحدة بس من public.dashboard_link_restaurant بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_link_restaurant'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_link_restaurant(p_token text, p_code text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.dashboard_sessions;
begin
  if coalesce(btrim(p_token), '') = '' then
    raise exception 'الجلسة مطلوبة، سجّل دخول تاني' using errcode = '28000';
  end if;

  select * into v_session
  from public.dashboard_sessions s
  where s.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
    and s.revoked_at is null
    and s.expires_at > now();

  if not found then
    raise exception 'الجلسة انتهت، سجّل دخول تاني' using errcode = '28000';
  end if;

  if v_session.kind <> 'owner' then
    return jsonb_build_object('ok', false, 'error', 'الجلسة دي جلسة فرع. ادخل باسم المستخدم أو بكود المطعم.');
  end if;

  return public.link_account_to_shop(v_session.owner_account_id, p_code);
end;
$$;

-- ----------------------------------------------------------------------------
-- 6) المطعم وفروعه لشاشة «المزيد»
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_restaurant بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_restaurant'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_restaurant(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.dashboard_sessions;
  v_account public.owner_accounts;
  v_shop    public.shops;
begin
  if coalesce(btrim(p_token), '') = '' then
    raise exception 'الجلسة مطلوبة، سجّل دخول تاني' using errcode = '28000';
  end if;

  select * into v_session
  from public.dashboard_sessions s
  where s.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
    and s.revoked_at is null
    and s.expires_at > now();

  if not found then
    raise exception 'الجلسة انتهت، سجّل دخول تاني' using errcode = '28000';
  end if;

  if v_session.kind <> 'owner' then
    return jsonb_build_object('ok', true, 'linked', false, 'kind', 'branch');
  end if;

  select * into v_account from public.owner_accounts a where a.id = v_session.owner_account_id;

  if v_account.shop_id is null then
    return jsonb_build_object(
      'ok', true,
      'linked', false,
      'kind', 'owner',
      'username', v_account.username
    );
  end if;

  select * into v_shop from public.shops s where s.id = v_account.shop_id;

  return jsonb_build_object(
    'ok', true,
    'linked', true,
    'kind', 'owner',
    'username', v_account.username,
    'shop_id', v_shop.id,
    'shop_name', v_shop.name,
    'shop_code', v_shop.code,
    'branches', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', b.id,
            'name', b.name,
            'code', b.code,
            'currency', b.currency,
            'last_seen_at', b.last_seen_at
          )
          order by b.created_at
        ),
        '[]'::jsonb
      )
      from public.branches b
      where b.shop_id = v_shop.id
    )
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 7) دخول المالك: اسم المستخدم أو الإيميل أو كود المطعم
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_login_owner بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_login_owner'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_login_owner(
  p_username text,
  p_password text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account  public.owner_accounts;
  v_token    text;
  v_expires  timestamptz := now() + interval '12 hours';
  v_generic  text := 'اسم المستخدم أو كلمة السر غلط';
  v_branches integer;
  v_ip_until timestamptz;
  v_key      text;
  v_email    text;
  v_shop     public.shops;
begin
  if coalesce(btrim(p_username), '') = '' or coalesce(p_password, '') = '' then
    raise exception 'اسم المستخدم وكلمة السر مطلوبين' using errcode = '22023';
  end if;

  v_key := lower(btrim(p_username));

  -- محاولات كتير من نفس العنوان: بنرفض قبل أي فحص تاني.
  v_ip_until := public.dashboard_ip_blocked_until('owner', v_key);
  if v_ip_until is not null then
    return jsonb_build_object(
      'ok', false,
      'error', 'محاولات كتير غلط من الجهاز ده. جرّب تاني بعد شوية.',
      'retry_after', v_ip_until
    );
  end if;

  -- 1) اسم المستخدم
  select * into v_account
  from public.owner_accounts a
  where a.username_key = v_key;

  -- 2) كود المطعم
  if not found then
    select a.* into v_account
    from public.shops s
    join public.owner_accounts a on a.user_id = s.owner_id
    where upper(btrim(s.code)) = upper(btrim(p_username))
    limit 1;
  end if;

  -- 3) الإيميل
  if not found then
    select a.* into v_account
    from public.owner_accounts a
    join auth.users u on u.id = a.user_id
    where lower(btrim(u.email)) = v_key
    limit 1;
  end if;

  if not found then
    perform public.dashboard_note_failure('owner', v_key);
    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  if v_account.password_hash is null then
    return jsonb_build_object(
      'ok', false,
      'error', 'الحساب ده لسه ما اتظبطتلوش كلمة سر. اعمل حساب على الموقع أو غيّر كلمة السر من إعدادات جهاز الفرع.'
    );
  end if;

  -- قفل الحساب آخر حل: بيتفعّل بس بعد محاولات كتير من عناوين مختلفة،
  -- وعددها أكبر بكتير من أي حد بيكتب باسوره غلط.
  if v_account.locked_until is not null and v_account.locked_until > now() then
    return jsonb_build_object(
      'ok', false,
      'error', 'محاولات كتير غلط على الحساب ده. جرّب تاني بعد شوية.',
      'locked_until', v_account.locked_until
    );
  end if;

  if not public.dashboard_password_ok(p_password, v_account.password_hash) then
    perform public.dashboard_note_failure('owner', v_key);
    update public.owner_accounts
       set failed_count = case when failed_count + 1 >= 100 then 0 else failed_count + 1 end,
           locked_until = case when failed_count + 1 >= 100 then now() + interval '30 minutes' else locked_until end
     where id = v_account.id;
    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  perform public.dashboard_clear_failures('owner', v_key);

  update public.owner_accounts
     set failed_count = 0,
         locked_until = null,
         last_login_at = now()
   where id = v_account.id;

  v_token := public.dashboard_new_token();

  insert into public.dashboard_sessions (kind, owner_account_id, token_hash, expires_at)
  values ('owner', v_account.id, encode(extensions.digest(v_token, 'sha256'), 'hex'), v_expires);

  delete from public.dashboard_sessions
  where owner_account_id = v_account.id
    and expires_at < now() - interval '7 days';

  select count(*) into v_branches
  from public.branches b
  where b.shop_id = v_account.shop_id
     or lower(btrim(coalesce(b.owner_username, ''))) = v_account.username_key
     or exists (
       select 1 from public.owner_branch_links l
       where l.owner_account_id = v_account.id and l.branch_id = b.id
     );

  select u.email into v_email from auth.users u where u.id = v_account.user_id;

  select * into v_shop from public.shops s where s.id = v_account.shop_id;

  return jsonb_build_object(
    'ok', true,
    'kind', 'owner',
    'token', v_token,
    'expires_at', v_expires,
    'username', v_account.username,
    'email', v_email,
    'shop_name', v_shop.name,
    'shop_code', v_shop.code,
    'branches', v_branches
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 8) فروع الجلسة: فروع المطعم كلها، أو الفروع اللي بنفس اسم المستخدم
--    (الاسم لوحده فضل شغال للفروع اللي اتسجلت قبل كود المطعم)
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_session_branch_ids بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_session_branch_ids'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_session_branch_ids(p_token text)
returns uuid[]
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.dashboard_sessions;
begin
  if coalesce(btrim(p_token), '') = '' then
    raise exception 'الجلسة مطلوبة، سجّل دخول تاني' using errcode = '28000';
  end if;

  select * into v_session
  from public.dashboard_sessions s
  where s.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
    and s.revoked_at is null
    and s.expires_at > now();

  if not found then
    raise exception 'الجلسة انتهت، سجّل دخول تاني' using errcode = '28000';
  end if;

  update public.dashboard_sessions set last_used_at = now() where id = v_session.id;

  if v_session.kind = 'branch' then
    return array[v_session.branch_id];
  end if;

  return (
    select coalesce(array_agg(b.id order by b.created_at), '{}'::uuid[])
    from public.branches b
    join public.owner_accounts a on a.id = v_session.owner_account_id
    where b.shop_id = a.shop_id
       or lower(btrim(coalesce(b.owner_username, ''))) = a.username_key
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 9) معلومات الجلسة: بتضيف كود المطعم
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_session_info بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_session_info'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_session_info(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.dashboard_sessions;
  v_account public.owner_accounts;
  v_branch  public.branches;
  v_shop    public.shops;
  v_ids     uuid[];
begin
  v_ids := public.dashboard_session_branch_ids(p_token);

  select * into v_session
  from public.dashboard_sessions s
  where s.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
    and s.revoked_at is null
    and s.expires_at > now();

  if v_session.kind = 'owner' then
    select * into v_account from public.owner_accounts a where a.id = v_session.owner_account_id;
    select * into v_shop from public.shops s where s.id = v_account.shop_id;

    return jsonb_build_object(
      'ok', true,
      'kind', 'owner',
      'username', v_account.username,
      'shop_name', v_shop.name,
      'shop_code', v_shop.code,
      'expires_at', v_session.expires_at,
      'branches', cardinality(v_ids)
    );
  end if;

  select * into v_branch from public.branches b where b.id = v_session.branch_id;

  return jsonb_build_object(
    'ok', true,
    'kind', 'branch',
    'username', null,
    'branch', jsonb_build_object(
      'id', v_branch.id,
      'name', v_branch.name,
      'code', v_branch.code,
      'currency', v_branch.currency
    ),
    'expires_at', v_session.expires_at,
    'branches', 1
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 10) أول مطعم من تطبيق الفرع عند أول تشغيل
--     التطبيق بيدخل بمفتاح anon، فمفيش حساب. الحماية: حد للمحاولات من نفس
--     العنوان، وكود فرع مش مستخدم، ومفتاح تكرار (p_device_ref) عشان إعادة
--     المحاولة بعد انقطاع الشبكة ما تعملش مطعم تاني.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.register_new_restaurant بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text','text','text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'register_new_restaurant'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.register_new_restaurant(
  p_restaurant_name text,
  p_branch_name     text,
  p_branch_code     text,
  p_currency        text default 'EGP',
  p_timezone        text default 'Africa/Cairo',
  p_device_ref      text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_name   text := btrim(coalesce(p_restaurant_name, ''));
  v_branch text := btrim(coalesce(p_branch_name, ''));
  v_code   text := upper(nullif(btrim(coalesce(p_branch_code, '')), ''));
  v_cur    text := upper(coalesce(nullif(btrim(p_currency), ''), 'EGP'));
  v_ref    text := nullif(btrim(coalesce(p_device_ref, '')), '');
  v_shop   public.shops;
  v_row    public.branches;
  v_slug   text;
begin
  if v_name = '' then
    raise exception 'اسم المطعم مطلوب' using errcode = '22023';
  end if;

  if v_branch = '' then
    raise exception 'اسم الفرع مطلوب' using errcode = '22023';
  end if;

  if v_code is null then
    raise exception 'كود الفرع مطلوب' using errcode = '22023';
  end if;

  if v_cur not in ('EGP', 'SAR') then
    raise exception 'العملة لازم تكون EGP أو SAR' using errcode = '22023';
  end if;

  -- إعادة محاولة لنفس الجهاز: بنرجّع نفس المطعم بدل ما نعمل واحد تاني.
  if v_ref is not null then
    select * into v_shop from public.shops s where s.device_ref = v_ref;

    if found then
      select * into v_row
      from public.branches b
      where b.shop_id = v_shop.id
      order by b.created_at
      limit 1;

      return jsonb_build_object(
        'ok', true,
        'existing', true,
        'shop_id', v_shop.id,
        'shop_name', v_shop.name,
        'shop_code', v_shop.code,
        'branch_id', v_row.id,
        'branch_name', v_row.name,
        'branch_code', v_row.code,
        'currency', v_row.currency,
        'ingest_key', v_row.ingest_key,
        'menu_slug', public.ensure_menu_slug(v_row.id),
        'menu_url', public.menu_url(public.ensure_menu_slug(v_row.id))
      );
    end if;
  end if;

  if not public.rate_ok(coalesce(public.request_ip(), '0.0.0.0'), 'new_restaurant', 5, 3600) then
    raise exception 'محاولات كتير من الجهاز ده. جرّب تاني بعد شوية.' using errcode = '22023';
  end if;

  if exists (select 1 from public.branches b where upper(coalesce(b.code, '')) = v_code) then
    return jsonb_build_object('ok', false, 'error', 'كود الفرع ده مستخدم قبل كده. اختار كود تاني.');
  end if;

  insert into public.shops (name, device_ref)
  values (v_name, v_ref)
  returning * into v_shop;

  insert into public.branches (shop_id, name, code, currency, timezone)
  values (
    v_shop.id,
    v_branch,
    v_code,
    v_cur,
    coalesce(nullif(btrim(p_timezone), ''), 'Africa/Cairo')
  )
  returning * into v_row;

  v_slug := public.ensure_menu_slug(v_row.id);

  return jsonb_build_object(
    'ok', true,
    'existing', false,
    'shop_id', v_shop.id,
    'shop_name', v_shop.name,
    'shop_code', v_shop.code,
    'branch_id', v_row.id,
    'branch_name', v_row.name,
    'branch_code', v_row.code,
    'currency', v_row.currency,
    'ingest_key', v_row.ingest_key,
    'menu_slug', v_slug,
    'menu_url', public.menu_url(v_slug)
  );
end;
$$;


-- ----------------------------------------------------------------------------
-- 13) استرجاع كلمة السر من الجهاز الرئيسي (من غير إيميل)
--     المالك بيكتب إيميله أو اسم المستخدم أو كود المطعم على الموقع، والطلب
--     بيوصل للجهاز الرئيسي: أول فرع في المطعم، الجهاز المعتمد عليه. صاحب
--     المطعم بيكتب كلمة السر الجديدة هناك، وبتشتغل على الموقع على طول.
-- ----------------------------------------------------------------------------
create table if not exists public.owner_password_resets (
  id               uuid primary key default gen_random_uuid(),
  owner_account_id uuid not null references public.owner_accounts (id) on delete cascade,
  shop_id          uuid references public.shops (id) on delete cascade,
  branch_id        uuid references public.branches (id) on delete set null,
  asked_text       text,
  asked_ip         text,
  state            text not null default 'pending'
                     check (state in ('pending', 'done', 'canceled', 'expired')),
  created_at       timestamptz not null default now(),
  expires_at       timestamptz not null default now() + interval '24 hours',
  done_at          timestamptz,
  done_from_machine text
);

create index if not exists owner_password_resets_branch_idx
  on public.owner_password_resets (branch_id, state, created_at desc);
create index if not exists owner_password_resets_account_idx
  on public.owner_password_resets (owner_account_id, state, created_at desc);

alter table public.owner_password_resets enable row level security;
-- مفيش أي policy: الطلبات بتتقرا وتتكتب من الدوال بس.

-- الجهاز الرئيسي: أول فرع اتعمل في المطعم
-- حارس: نسخة واحدة بس من public.shop_main_branch بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'shop_main_branch'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.shop_main_branch(p_shop_id uuid)
returns public.branches
language sql
stable
security definer
set search_path = ''
as $$
  select b.*
  from public.branches b
  where b.shop_id = p_shop_id
  order by b.created_at
  limit 1
$$;

-- حساب واحد من أي حاجة المالك بيعرفها: اسم المستخدم، الإيميل، أو كود المطعم
-- حارس: نسخة واحدة بس من public.resolve_owner_account بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'resolve_owner_account'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.resolve_owner_account(p_identifier text)
returns public.owner_accounts
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_key     text := lower(btrim(coalesce(p_identifier, '')));
  v_account public.owner_accounts;
begin
  if v_key = '' then
    return null;
  end if;

  select * into v_account from public.owner_accounts a where a.username_key = v_key;
  if found then
    return v_account;
  end if;

  select a.* into v_account
  from public.shops s
  join public.owner_accounts a on a.user_id = s.owner_id
  where upper(btrim(s.code)) = upper(btrim(p_identifier))
  limit 1;
  if found then
    return v_account;
  end if;

  select a.* into v_account
  from public.owner_accounts a
  join auth.users u on u.id = a.user_id
  where lower(btrim(u.email)) = v_key
  limit 1;

  return v_account;
end;
$$;

-- الموقع بيبعت الطلب
-- حارس: نسخة واحدة بس من public.owner_reset_request بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'owner_reset_request'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.owner_reset_request(p_identifier text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account public.owner_accounts;
  v_branch  public.branches;
  v_pending public.owner_password_resets;
  v_ip      text := coalesce(public.request_ip(), '0.0.0.0');
begin
  if coalesce(btrim(p_identifier), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'اكتب إيميلك أو اسم المستخدم');
  end if;

  if not public.rate_ok(v_ip, 'owner_reset', 5, 3600) then
    return jsonb_build_object('ok', false, 'error', 'طلبات كتير من الجهاز ده. جرّب تاني بعد شوية.');
  end if;

  v_account := public.resolve_owner_account(p_identifier);

  if v_account.id is null then
    return jsonb_build_object('ok', false, 'error', 'مفيش حساب بالبيانات دي. راجع الإيميل أو اسم المستخدم.');
  end if;

  if v_account.shop_id is null then
    return jsonb_build_object(
      'ok', false,
      'error', 'الحساب ده لسه مش مربوط بمطعم، فمفيش جهاز يستقبل الطلب. اربط المطعم الأول أو غيّر كلمة السر من إعدادات جهاز الفرع.'
    );
  end if;

  v_branch := public.shop_main_branch(v_account.shop_id);

  if v_branch.id is null or v_branch.approved_machine_id is null then
    return jsonb_build_object(
      'ok', false,
      'no_device', true,
      'error', 'المطعم لسه مالوش جهاز رئيسي معتمد، فمفيش جهاز يغيّر منه كلمة السر. افتح تطبيق الكاشير على الجهاز الرئيسي واعتمده، وبعدها اطلب تاني.'
    );
  end if;

  select * into v_pending
  from public.owner_password_resets r
  where r.owner_account_id = v_account.id
    and r.state = 'pending'
    and r.expires_at > now()
  order by r.created_at desc
  limit 1;

  if found then
    return jsonb_build_object(
      'ok', true,
      'existing', true,
      'request_id', v_pending.id,
      'branch_name', v_branch.name,
      'device_label', v_branch.approved_machine_label,
      'expires_at', v_pending.expires_at
    );
  end if;

  insert into public.owner_password_resets (owner_account_id, shop_id, branch_id, asked_text, asked_ip)
  values (v_account.id, v_account.shop_id, v_branch.id, btrim(p_identifier), v_ip)
  returning * into v_pending;

  return jsonb_build_object(
    'ok', true,
    'existing', false,
    'request_id', v_pending.id,
    'branch_name', v_branch.name,
    'device_label', v_branch.approved_machine_label,
    'expires_at', v_pending.expires_at
  );
end;
$$;

-- الموقع بيسأل: الجهاز نفّذ الطلب؟
-- حارس: نسخة واحدة بس من public.owner_reset_state بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'owner_reset_state'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.owner_reset_state(p_request_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row public.owner_password_resets;
begin
  select * into v_row from public.owner_password_resets r where r.id = p_request_id;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'الطلب مش موجود');
  end if;

  if v_row.state = 'pending' and v_row.expires_at <= now() then
    update public.owner_password_resets set state = 'expired' where id = v_row.id;
    v_row.state := 'expired';
  end if;

  return jsonb_build_object('ok', true, 'state', v_row.state, 'done_at', v_row.done_at);
end;
$$;

-- الجهاز بيسأل عن الطلبات اللي مستنياها
-- حارس: نسخة واحدة بس من public.branch_password_resets بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'branch_password_resets'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.branch_password_resets(
  p_branch_id  uuid,
  p_ingest_key text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch public.branches;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'الفرع أو المفتاح غلط' using errcode = '28000';
  end if;

  update public.owner_password_resets r
     set state = 'expired'
   where r.branch_id = v_branch.id
     and r.state = 'pending'
     and r.expires_at <= now();

  return coalesce((
    select jsonb_agg(
             jsonb_build_object(
               'id', r.id,
               'username', a.username,
               'asked_text', r.asked_text,
               'asked_at', r.created_at,
               'expires_at', r.expires_at
             )
             order by r.created_at
           )
    from public.owner_password_resets r
    join public.owner_accounts a on a.id = r.owner_account_id
    where r.branch_id = v_branch.id
      and r.state = 'pending'
  ), '[]'::jsonb);
end;
$$;

-- الجهاز الرئيسي: كلمة سر المالك اللي بتتكتب في إعدادات الجهاز هي كلمة السر
-- على الموقع. مفيش شاشة استعادة منفصلة: أول ما كلمة السر تتغير على الفرع
-- الرئيسي، بتنسخ لحساب المالك على الموقع ولحساب Auth، والطلب المعلّق بيتقفل.
-- حارس: نسخة واحدة بس من public.sync_owner_password_from_main_branch بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'sync_owner_password_from_main_branch'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.sync_owner_password_from_main_branch()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account public.owner_accounts;
begin
  if new.login_password_hash is null
     or new.login_password_hash is not distinct from old.login_password_hash then
    return new;
  end if;

  -- الفرع الرئيسي بس: أول فرع اتعمل في المطعم
  if exists (
    select 1
    from public.branches b
    where b.shop_id = new.shop_id
      and b.id <> new.id
      and b.created_at < new.created_at
  ) then
    return new;
  end if;

  select * into v_account
  from public.owner_accounts a
  where a.shop_id = new.shop_id
  order by a.created_at
  limit 1;

  if not found then
    return new;
  end if;

  update public.owner_accounts
     set password_hash = new.login_password_hash,
         failed_count = 0,
         locked_until = null,
         updated_at = now()
   where id = v_account.id;

  if v_account.user_id is not null then
    update auth.users
       set encrypted_password = new.login_password_hash,
           updated_at = now()
     where id = v_account.user_id;
  end if;

  update public.dashboard_sessions
     set revoked_at = now()
   where owner_account_id = v_account.id
     and revoked_at is null;

  update public.owner_password_resets
     set state = 'done',
         done_at = now(),
         done_from_machine = new.approved_machine_id
   where owner_account_id = v_account.id
     and state = 'pending';

  return new;
end;
$$;

drop trigger if exists branches_owner_password_sync on public.branches;
create trigger branches_owner_password_sync
  after update of login_password_hash on public.branches
  for each row execute function public.sync_owner_password_from_main_branch();


-- ----------------------------------------------------------------------------
-- 14) كود الفرع: ربط فرع واحد من غير ما يفتح باقي المطعم
--     كود المطعم بيفتح كل فروعه. كود الفرع بيفتح الفرع ده لوحده تحت نفس
--     الحساب، والفرع بيتسجل في owner_branch_links.
-- ----------------------------------------------------------------------------
create table if not exists public.owner_branch_links (
  owner_account_id uuid not null references public.owner_accounts (id) on delete cascade,
  branch_id        uuid not null references public.branches (id) on delete cascade,
  created_at       timestamptz not null default now(),
  primary key (owner_account_id, branch_id)
);

alter table public.owner_branch_links enable row level security;
-- مفيش أي policy: الجدول بيتقرا ويتكتب من الدوال بس.

-- حارس: نسخة واحدة بس من public.link_account_to_shop بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'link_account_to_shop'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.link_account_to_shop(
  p_account_id uuid,
  p_code       text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account public.owner_accounts;
  v_shop    public.shops;
  v_branch  public.branches;
  v_other   uuid;
  v_shop_of text;
begin
  if p_account_id is null then
    return jsonb_build_object('ok', false, 'error', 'مفيش حساب');
  end if;

  if coalesce(btrim(p_code), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'اكتب كود المطعم أو كود الفرع');
  end if;

  select * into v_account from public.owner_accounts a where a.id = p_account_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'الحساب مش موجود');
  end if;

  -- 1) كود المطعم: كل الفروع
  select * into v_shop
  from public.shops s
  where upper(btrim(s.code)) = upper(btrim(p_code))
  limit 1;

  if found then
    if v_shop.owner_id is not null and v_shop.owner_id is distinct from v_account.user_id then
      return jsonb_build_object('ok', false, 'error', 'المطعم ده مربوط بحساب تاني.');
    end if;

    if v_account.shop_id is not null and v_account.shop_id <> v_shop.id then
      return jsonb_build_object('ok', false, 'error', 'حسابك مربوط بمطعم تاني بالفعل.');
    end if;

    if v_account.user_id is not null then
      select s.id into v_other
      from public.shops s
      where s.owner_id = v_account.user_id and s.id <> v_shop.id
      limit 1;

      if v_other is not null then
        return jsonb_build_object('ok', false, 'error', 'حسابك مربوط بمطعم تاني بالفعل.');
      end if;
    end if;

    update public.shops
       set owner_id = coalesce(v_account.user_id, owner_id),
           owner_email = coalesce(
             owner_email,
             (select u.email from auth.users u where u.id = v_account.user_id)
           )
     where id = v_shop.id
     returning * into v_shop;

    update public.owner_accounts
       set shop_id = v_shop.id,
           updated_at = now()
     where id = v_account.id;

    if v_account.user_id is not null then
      update public.branches b
         set owner_id = v_account.user_id
       where b.shop_id = v_shop.id
         and b.owner_id is null;
    end if;

    return jsonb_build_object(
      'ok', true,
      'scope', 'shop',
      'shop_id', v_shop.id,
      'shop_name', v_shop.name,
      'shop_code', v_shop.code,
      'branches', (
        select coalesce(
          jsonb_agg(
            jsonb_build_object(
              'id', b.id,
              'name', b.name,
              'code', b.code,
              'currency', b.currency,
              'last_seen_at', b.last_seen_at
            )
            order by b.created_at
          ),
          '[]'::jsonb
        )
        from public.branches b
        where b.shop_id = v_shop.id
      )
    );
  end if;

  -- 2) كود فرع: الفرع ده لوحده
  select * into v_branch
  from public.branches b
  where upper(coalesce(b.code, '')) = upper(btrim(p_code))
  limit 1;

  if not found then
    return jsonb_build_object(
      'ok', false,
      'error', 'الكود ده مش كود مطعم ولا كود فرع. راجع الكود اللي ظهر في شاشة التسطيب.'
    );
  end if;

  if v_branch.owner_id is not null and v_branch.owner_id is distinct from v_account.user_id then
    return jsonb_build_object('ok', false, 'error', 'الفرع ده مربوط بحساب تاني.');
  end if;

  insert into public.owner_branch_links (owner_account_id, branch_id)
  values (v_account.id, v_branch.id)
  on conflict do nothing;

  if v_account.user_id is not null then
    update public.branches b
       set owner_id = v_account.user_id
     where b.id = v_branch.id
       and b.owner_id is null;
  end if;

  select s.name into v_shop_of from public.shops s where s.id = v_branch.shop_id;

  return jsonb_build_object(
    'ok', true,
    'scope', 'branch',
    'shop_name', v_shop_of,
    'branch', jsonb_build_object(
      'id', v_branch.id,
      'name', v_branch.name,
      'code', v_branch.code,
      'currency', v_branch.currency
    ),
    'branches', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', b.id,
            'name', b.name,
            'code', b.code,
            'currency', b.currency,
            'last_seen_at', b.last_seen_at
          )
          order by b.created_at
        ),
        '[]'::jsonb
      )
      from public.branches b
      where b.shop_id = v_account.shop_id
         or lower(btrim(coalesce(b.owner_username, ''))) = v_account.username_key
         or exists (
           select 1 from public.owner_branch_links l
           where l.owner_account_id = v_account.id and l.branch_id = b.id
         )
    )
  );
end;
$$;

-- فروع الجلسة: فروع المطعم، أو الفروع اللي بنفس اسم المستخدم، أو الفروع
-- اللي اتضافت بكود الفرع.
-- حارس: نسخة واحدة بس من public.dashboard_session_branch_ids بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_session_branch_ids'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_session_branch_ids(p_token text)
returns uuid[]
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.dashboard_sessions;
begin
  if coalesce(btrim(p_token), '') = '' then
    raise exception 'الجلسة مطلوبة، سجّل دخول تاني' using errcode = '28000';
  end if;

  select * into v_session
  from public.dashboard_sessions s
  where s.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
    and s.revoked_at is null
    and s.expires_at > now();

  if not found then
    raise exception 'الجلسة انتهت، سجّل دخول تاني' using errcode = '28000';
  end if;

  update public.dashboard_sessions set last_used_at = now() where id = v_session.id;

  if v_session.kind = 'branch' then
    return array[v_session.branch_id];
  end if;

  return (
    select coalesce(array_agg(b.id order by b.created_at), '{}'::uuid[])
    from public.branches b
    join public.owner_accounts a on a.id = v_session.owner_account_id
    where b.shop_id = a.shop_id
       or lower(btrim(coalesce(b.owner_username, ''))) = a.username_key
       or exists (
         select 1 from public.owner_branch_links l
         where l.owner_account_id = a.id and l.branch_id = b.id
       )
  );
end;
$$;

-- استعادة كلمة السر: لو الحساب مربوط بفرع بس، الطلب بيروح لمطعم الفرع ده
-- حارس: نسخة واحدة بس من public.owner_reset_request بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'owner_reset_request'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.owner_reset_request(p_identifier text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account public.owner_accounts;
  v_shop_id uuid;
  v_branch  public.branches;
  v_pending public.owner_password_resets;
  v_ip      text := coalesce(public.request_ip(), '0.0.0.0');
begin
  if coalesce(btrim(p_identifier), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'اكتب إيميلك أو اسم المستخدم');
  end if;

  if not public.rate_ok(v_ip, 'owner_reset', 5, 3600) then
    return jsonb_build_object('ok', false, 'error', 'طلبات كتير من الجهاز ده. جرّب تاني بعد شوية.');
  end if;

  v_account := public.resolve_owner_account(p_identifier);

  if v_account.id is null then
    return jsonb_build_object('ok', false, 'error', 'مفيش حساب بالبيانات دي. راجع الإيميل أو اسم المستخدم.');
  end if;

  v_shop_id := v_account.shop_id;

  if v_shop_id is null then
    select b.shop_id into v_shop_id
    from public.owner_branch_links l
    join public.branches b on b.id = l.branch_id
    where l.owner_account_id = v_account.id
    order by l.created_at
    limit 1;
  end if;

  if v_shop_id is null then
    return jsonb_build_object(
      'ok', false,
      'error', 'الحساب ده لسه مش مربوط بمطعم، فمفيش جهاز يستقبل الطلب. اربط المطعم الأول أو غيّر كلمة السر من إعدادات جهاز الفرع.'
    );
  end if;

  v_branch := public.shop_main_branch(v_shop_id);

  if v_branch.id is null or v_branch.approved_machine_id is null then
    return jsonb_build_object(
      'ok', false,
      'no_device', true,
      'error', 'المطعم لسه مالوش جهاز رئيسي معتمد، فمفيش جهاز يغيّر منه كلمة السر. افتح تطبيق الكاشير على الجهاز الرئيسي واعتمده، وبعدها اطلب تاني.'
    );
  end if;

  select * into v_pending
  from public.owner_password_resets r
  where r.owner_account_id = v_account.id
    and r.state = 'pending'
    and r.expires_at > now()
  order by r.created_at desc
  limit 1;

  if found then
    return jsonb_build_object(
      'ok', true,
      'existing', true,
      'request_id', v_pending.id,
      'branch_name', v_branch.name,
      'device_label', v_branch.approved_machine_label,
      'expires_at', v_pending.expires_at
    );
  end if;

  insert into public.owner_password_resets (owner_account_id, shop_id, branch_id, asked_text, asked_ip)
  values (v_account.id, v_shop_id, v_branch.id, btrim(p_identifier), v_ip)
  returning * into v_pending;

  return jsonb_build_object(
    'ok', true,
    'existing', false,
    'request_id', v_pending.id,
    'branch_name', v_branch.name,
    'device_label', v_branch.approved_machine_label,
    'expires_at', v_pending.expires_at
  );
end;
$$;


-- ----------------------------------------------------------------------------
-- 15) إضافة فرع بكودين: كود المطعم + كود الفرع
--     كود المطعم بيعرّف المطعم، وكود الفرع بيعرّف الفرع الواحد تحته. الاتنين
--     مطلوبين، ومفيش تخمين: الفرع لازم يكون فعلًا تحت المطعم ده.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.link_account_to_branch بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'link_account_to_branch'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.link_account_to_branch(
  p_account_id  uuid,
  p_shop_code   text,
  p_branch_code text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account public.owner_accounts;
  v_shop    public.shops;
  v_branch  public.branches;
begin
  if p_account_id is null then
    return jsonb_build_object('ok', false, 'error', 'مفيش حساب');
  end if;

  if coalesce(btrim(p_shop_code), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'اكتب كود المطعم');
  end if;

  if coalesce(btrim(p_branch_code), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'اكتب كود الفرع');
  end if;

  select * into v_account from public.owner_accounts a where a.id = p_account_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'الحساب مش موجود');
  end if;

  select * into v_shop
  from public.shops s
  where upper(btrim(s.code)) = upper(btrim(p_shop_code))
  limit 1;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'كود المطعم غلط. راجع الكود اللي ظهر في شاشة التسطيب.');
  end if;

  select * into v_branch
  from public.branches b
  where b.shop_id = v_shop.id
    and upper(coalesce(b.code, '')) = upper(btrim(p_branch_code))
  limit 1;

  if not found then
    return jsonb_build_object(
      'ok', false,
      'error', 'الفرع ده مش تحت المطعم ده. راجع كود الفرع، أو اكتب كود المطعم اللي الفرع اتسطب تحته.'
    );
  end if;

  if v_branch.owner_id is not null and v_branch.owner_id is distinct from v_account.user_id then
    return jsonb_build_object('ok', false, 'error', 'الفرع ده مربوط بحساب تاني.');
  end if;

  insert into public.owner_branch_links (owner_account_id, branch_id)
  values (v_account.id, v_branch.id)
  on conflict do nothing;

  if v_account.user_id is not null then
    update public.branches b
       set owner_id = v_account.user_id
     where b.id = v_branch.id
       and b.owner_id is null;
  end if;

  return jsonb_build_object(
    'ok', true,
    'scope', 'branch',
    'shop_id', v_shop.id,
    'shop_name', v_shop.name,
    'shop_code', v_shop.code,
    'branch', jsonb_build_object(
      'id', v_branch.id,
      'name', v_branch.name,
      'code', v_branch.code,
      'currency', v_branch.currency
    ),
    'branches', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', b.id,
            'name', b.name,
            'code', b.code,
            'currency', b.currency,
            'last_seen_at', b.last_seen_at
          )
          order by b.created_at
        ),
        '[]'::jsonb
      )
      from public.branches b
      where b.shop_id = v_account.shop_id
         or lower(btrim(coalesce(b.owner_username, ''))) = v_account.username_key
         or exists (
           select 1 from public.owner_branch_links l
           where l.owner_account_id = v_account.id and l.branch_id = b.id
         )
    )
  );
end;
$$;

-- حارس: نسخة واحدة بس من public.dashboard_link_branch بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_link_branch'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_link_branch(
  p_token       text,
  p_shop_code   text,
  p_branch_code text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.dashboard_sessions;
begin
  if coalesce(btrim(p_token), '') = '' then
    raise exception 'الجلسة مطلوبة، سجّل دخول تاني' using errcode = '28000';
  end if;

  select * into v_session
  from public.dashboard_sessions s
  where s.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
    and s.revoked_at is null
    and s.expires_at > now();

  if not found then
    raise exception 'الجلسة انتهت، سجّل دخول تاني' using errcode = '28000';
  end if;

  if v_session.kind <> 'owner' then
    return jsonb_build_object('ok', false, 'error', 'الجلسة دي جلسة فرع. ادخل بحساب المالك.');
  end if;

  return public.link_account_to_branch(v_session.owner_account_id, p_shop_code, p_branch_code);
end;
$$;

-- حارس: نسخة واحدة بس من public.owner_link_branch بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'owner_link_branch'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.owner_link_branch(
  p_shop_code   text,
  p_branch_code text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := auth.uid();
  v_account public.owner_accounts;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول' using errcode = '28000';
  end if;

  select * into v_account from public.owner_accounts a where a.user_id = v_uid;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'اعمل حسابك الأول، وبعدها ضيف الفرع.');
  end if;

  return public.link_account_to_branch(v_account.id, p_shop_code, p_branch_code);
end;
$$;


-- ----------------------------------------------------------------------------
-- 16) استلام فرع بحساب جديد بكود المطعم + كود الفرع
--     لو المالك نسي حسابه خالص وعمل حساب جديد، الكودين بيعيدوا الفرع للحساب
--     الجديد: ملكية الفرع بتتنقل، والروابط القديمة بتتشال. الكودين مع بعض هما
--     الإثبات — كود الفرع بيتولد في التطبيق وصاحبه بس اللي شايفه.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.link_account_to_branch بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'link_account_to_branch'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.link_account_to_branch(
  p_account_id  uuid,
  p_shop_code   text,
  p_branch_code text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account public.owner_accounts;
  v_shop    public.shops;
  v_branch  public.branches;
begin
  if p_account_id is null then
    return jsonb_build_object('ok', false, 'error', 'مفيش حساب');
  end if;

  if coalesce(btrim(p_shop_code), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'اكتب كود المطعم');
  end if;

  if coalesce(btrim(p_branch_code), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'اكتب كود الفرع');
  end if;

  select * into v_account from public.owner_accounts a where a.id = p_account_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'الحساب مش موجود');
  end if;

  select * into v_shop
  from public.shops s
  where upper(btrim(s.code)) = upper(btrim(p_shop_code))
  limit 1;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'كود المطعم غلط. راجع الكود اللي ظهر في شاشة التسطيب.');
  end if;

  select * into v_branch
  from public.branches b
  where b.shop_id = v_shop.id
    and upper(coalesce(b.code, '')) = upper(btrim(p_branch_code))
  limit 1;

  if not found then
    return jsonb_build_object(
      'ok', false,
      'error', 'الفرع ده مش تحت المطعم ده. راجع كود الفرع، أو اكتب كود المطعم اللي الفرع اتسطب تحته.'
    );
  end if;

  -- الكودين صح: الفرع بيتنقل للحساب ده، وأي ربط قديم للفرع بيتشال.
  update public.branches b
     set owner_id = v_account.user_id
   where b.id = v_branch.id
     and v_account.user_id is not null
     and b.owner_id is distinct from v_account.user_id;

  delete from public.owner_branch_links l
   where l.branch_id = v_branch.id
     and l.owner_account_id <> v_account.id;

  insert into public.owner_branch_links (owner_account_id, branch_id)
  values (v_account.id, v_branch.id)
  on conflict do nothing;

  return jsonb_build_object(
    'ok', true,
    'scope', 'branch',
    'shop_id', v_shop.id,
    'shop_name', v_shop.name,
    'shop_code', v_shop.code,
    'branch', jsonb_build_object(
      'id', v_branch.id,
      'name', v_branch.name,
      'code', v_branch.code,
      'currency', v_branch.currency
    ),
    'branches', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', b.id,
            'name', b.name,
            'code', b.code,
            'currency', b.currency,
            'last_seen_at', b.last_seen_at
          )
          order by b.created_at
        ),
        '[]'::jsonb
      )
      from public.branches b
      where b.shop_id = v_account.shop_id
         or lower(btrim(coalesce(b.owner_username, ''))) = v_account.username_key
         or exists (
           select 1 from public.owner_branch_links l
           where l.owner_account_id = v_account.id and l.branch_id = b.id
         )
    )
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 17) تغيير كلمة السر من داخل الموقع
--     المالك بيكتب كلمة السر الحالية والجديدة. الاتنين بيتحدثوا: حساب الموقع
--     وحساب Auth، فالدخول بكود المطعم أو الاسم أو الإيميل بيفضل بكلمة واحدة.
--     باقي جلسات الحساب بتتلغي، والجلسة اللي بيعمل منها التغيير بتفضل شغالة.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_change_password بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_change_password'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_change_password(
  p_token        text,
  p_current      text,
  p_new          text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.dashboard_sessions;
  v_account public.owner_accounts;
begin
  if coalesce(btrim(p_token), '') = '' then
    raise exception 'الجلسة مطلوبة، سجّل دخول تاني' using errcode = '28000';
  end if;

  select * into v_session
  from public.dashboard_sessions s
  where s.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
    and s.revoked_at is null
    and s.expires_at > now();

  if not found then
    raise exception 'الجلسة انتهت، سجّل دخول تاني' using errcode = '28000';
  end if;

  if v_session.kind <> 'owner' then
    return jsonb_build_object('ok', false, 'error', 'الجلسة دي جلسة فرع. ادخل بحساب المالك.');
  end if;

  if length(coalesce(p_new, '')) < 8 then
    return jsonb_build_object('ok', false, 'error', 'كلمة السر الجديدة لازم 8 حروف على الأقل');
  end if;

  if p_new = p_current then
    return jsonb_build_object('ok', false, 'error', 'كلمة السر الجديدة زي القديمة. اكتب واحدة تانية.');
  end if;

  select * into v_account from public.owner_accounts a where a.id = v_session.owner_account_id;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'الحساب مش موجود');
  end if;

  if v_account.password_hash is null then
    return jsonb_build_object('ok', false, 'error', 'الحساب ده لسه ما اتظبطتلوش كلمة سر.');
  end if;

  if not public.dashboard_password_ok(p_current, v_account.password_hash) then
    perform public.dashboard_note_failure('owner', v_account.username_key);
    return jsonb_build_object('ok', false, 'error', 'كلمة السر الحالية غلط');
  end if;

  perform public.dashboard_clear_failures('owner', v_account.username_key);

  update public.owner_accounts
     set password_hash = extensions.crypt(p_new, extensions.gen_salt('bf')),
         failed_count = 0,
         locked_until = null,
         updated_at = now()
   where id = v_account.id;

  if v_account.user_id is not null then
    update auth.users
       set encrypted_password = extensions.crypt(p_new, extensions.gen_salt('bf')),
           updated_at = now()
     where id = v_account.user_id;
  end if;

  -- باقي الأجهزة بتخرج، والجهاز ده بيفضل داخل
  update public.dashboard_sessions
     set revoked_at = now()
   where owner_account_id = v_account.id
     and revoked_at is null
     and id <> v_session.id;

  return jsonb_build_object('ok', true, 'changed_at', now());
end;
$$;


-- ----------------------------------------------------------------------------
-- 18) عنوان الموقع في الإعدادات
--     menu_url (12) وtable_url (8) بيقروا app_settings.public_site_url. لو الصف
--     ده مش موجود، الرابط بيرجع فاضي، والتطبيق يقول «صفحة المنيو مش متظبطة»
--     حتى لو المنيو منشور. الصف بيتحط مرة واحدة، وما بيغطيش قيمة موجودة.
-- ----------------------------------------------------------------------------
insert into public.app_settings (key, value)
values ('public_site_url', 'https://egsoft.pages.dev')
on conflict (key) do nothing;

-- ----------------------------------------------------------------------------
-- 11) الصلاحيات
-- ----------------------------------------------------------------------------
revoke all on function public.owner_register(text, text, text, text) from public;
revoke all on function public.owner_register(text, text, text, text) from anon;
grant execute on function public.owner_register(text, text, text, text) to authenticated;

revoke all on function public.owner_sync_password() from public;
revoke all on function public.owner_sync_password() from anon;
grant execute on function public.owner_sync_password() to authenticated;

revoke all on function public.owner_link_restaurant(text) from public;
revoke all on function public.owner_link_restaurant(text) from anon;
grant execute on function public.owner_link_restaurant(text) to authenticated;

revoke all on function public.dashboard_change_password(text, text, text) from public;
grant execute on function public.dashboard_change_password(text, text, text) to anon, authenticated;

revoke all on function public.dashboard_link_branch(text, text, text) from public;
grant execute on function public.dashboard_link_branch(text, text, text) to anon, authenticated;

revoke all on function public.owner_link_branch(text, text) from public;
revoke all on function public.owner_link_branch(text, text) from anon;
grant execute on function public.owner_link_branch(text, text) to authenticated;

revoke all on function public.link_account_to_branch(uuid, text, text) from public;
revoke all on function public.link_account_to_branch(uuid, text, text) from anon;
revoke all on function public.link_account_to_branch(uuid, text, text) from authenticated;

revoke all on function public.link_account_to_shop(uuid, text) from public;
revoke all on function public.link_account_to_shop(uuid, text) from anon;
revoke all on function public.link_account_to_shop(uuid, text) from authenticated;

revoke all on function public.dashboard_link_restaurant(text, text) from public;
grant execute on function public.dashboard_link_restaurant(text, text) to anon, authenticated;

revoke all on function public.dashboard_restaurant(text) from public;
grant execute on function public.dashboard_restaurant(text) to anon, authenticated;

revoke all on function public.dashboard_login_owner(text, text) from public;
grant execute on function public.dashboard_login_owner(text, text) to anon, authenticated;

revoke all on function public.register_new_restaurant(text, text, text, text, text, text) from public;
grant execute on function public.register_new_restaurant(text, text, text, text, text, text) to anon, authenticated;

revoke all on function public.owner_reset_request(text) from public;
grant execute on function public.owner_reset_request(text) to anon, authenticated;

revoke all on function public.owner_reset_state(uuid) from public;
grant execute on function public.owner_reset_state(uuid) to anon, authenticated;

revoke all on function public.branch_password_resets(uuid, text) from public;
grant execute on function public.branch_password_resets(uuid, text) to anon, authenticated;

revoke all on function public.resolve_owner_account(text) from public;
revoke all on function public.resolve_owner_account(text) from anon;
revoke all on function public.resolve_owner_account(text) from authenticated;

revoke all on function public.shop_main_branch(uuid) from public;
revoke all on function public.shop_main_branch(uuid) from anon;
revoke all on function public.shop_main_branch(uuid) from authenticated;

-- ----------------------------------------------------------------------------
-- 12) تحقق
-- ----------------------------------------------------------------------------
do $$
declare
  v_col      integer;
  v_linked   integer;
  v_unlinked integer;
begin
  select count(*) into v_col
  from information_schema.columns
  where table_schema = 'public' and table_name = 'owner_accounts' and column_name = 'user_id';

  select count(*) into v_linked
  from public.owner_accounts a
  where a.user_id is not null;

  select count(*) into v_unlinked
  from public.shops s
  where s.owner_id is not null
    and not exists (select 1 from public.owner_accounts a where a.user_id = s.owner_id);

  raise notice 'owner_accounts.user_id: %', case when v_col = 1 then 'موجود' else 'ناقص' end;
  raise notice 'حسابات مربوطة بحساب Auth: %', v_linked;
  raise notice 'متاجر مالهاش حساب على الموقع: %', v_unlinked;
  raise notice 'owner_password_resets: %', case when to_regclass('public.owner_password_resets') is null then 'ناقص' else 'جاهز' end;
end;
$$;



-- ============================================================================
-- [19/36] egsoft-dashboard-retention.sql
-- عمر الاحتفاظ ووظايف pg_cron
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — عمر الاحتفاظ بالبيانات (تنظيف يومي بالعمر)
-- ملف تكميلي. بيتنفّذ بعد egsoft-dashboard-maintenance.sql (وبعد
-- egsoft-dashboard-complaints.sql اللي بيعمل جدول الشكاوى).
-- آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) عمود maintenance_tables.retention_days: أقصى عمر للصف في الجدول.
--      فاضي = مفيش حد بالعمر، والتنظيف بالحجم هو اللي شغال عليه بس.
--   2) الشكاوى: 30 يوم. أي شكوى عدّى عليها 30 يوم بتتمسح من القاعدة نفسها.
--   3) run_retention_cleanup(): بيمسح كل صف عدّى عليه retention_days،
--      كل يوم، مهما كان حجم القاعدة.
--   4) وظيفة pg_cron يومية الساعة 02:25 تشغّل الدالة دي (ومعاها وظيفتين
--      التنظيف بالحجم والتجميع اللي كانوا في المشروع الشغال بس).
--
-- الفرق بينه وبين run_storage_cleanup:
--   • run_storage_cleanup بيشتغل بس لما حجم البيانات يعدّي الهدف
--     (450 ميجا × 80%) وساعتها بيمسح الأقدم من keep_months (3 شهور).
--     يعني قاعدة صغيرة ممكن تقعد سنين من غير ما تمسح حاجة.
--   • run_retention_cleanup بيمسح بالعمر بس، كل يوم، مهما كان الحجم —
--     وده اللي بيخلي التخزين ثابت.
--
-- نفس القواعد: الجداول المحمية (maintenance_is_protected) مابتتنضفش،
-- عمود الوقت بيتحدد من maintenance_tables.time_column أو بيتكشف تلقائيًا،
-- وكل تشغيلة بتتسجل في maintenance_audit.
--
-- اتنفّذ على المشروع الشغال يوم 2026-12-28. أي تغيير هنا لازم يتنفّذ على
-- المشروع كمان، والعكس.
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- 1) عمود عمر الاحتفاظ
-- ----------------------------------------------------------------------------
alter table public.maintenance_tables
  add column if not exists retention_days integer;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'maintenance_tables_retention_days_check'
      and conrelid = 'public.maintenance_tables'::regclass
  ) then
    alter table public.maintenance_tables
      add constraint maintenance_tables_retention_days_check
      check (retention_days is null or (retention_days between 1 and 3650));
  end if;
end
$$;

comment on column public.maintenance_tables.retention_days is
  'أقصى عمر للصف بالأيام قبل ما run_retention_cleanup يمسحه. فاضي = مفيش حد بالعمر.';

-- ----------------------------------------------------------------------------
-- 2) الشكاوى: 30 يوم
--    لو الصف موجود بالفعل بنحط القيمة لو فاضية بس، عشان إعادة تنفيذ الملف
--    ما ترجّعش قيمة اتغيّرت بعدين.
-- ----------------------------------------------------------------------------
insert into public.maintenance_tables (table_name, time_column, retention_days, notes)
values ('complaints', 'created_at', 30, 'customer complaints')
on conflict (table_name) do update
  set time_column    = coalesce(maintenance_tables.time_column, excluded.time_column),
      retention_days = coalesce(maintenance_tables.retention_days, excluded.retention_days);

-- ----------------------------------------------------------------------------
-- 3) التنظيف بالعمر
--    بيدور على كل جدول في maintenance_tables ليه retention_days، بيمسح اللي
--    أقدم من العمر ده على دفعات (batch_size من maintenance_config)، وبيسجل
--    النتيجة في maintenance_audit.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.run_retention_cleanup بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'run_retention_cleanup'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.run_retention_cleanup()
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  cfg       record;
  v_rec     record;
  v_cutoff  timestamptz;
  v_batch   integer;
  v_rows    bigint;
  v_table   bigint;
  v_total   bigint := 0;
  v_tables  jsonb := '[]'::jsonb;
  v_err     text;
begin
  select * into cfg from public.maintenance_config where id;

  if cfg is null then
    return jsonb_build_object('ok', false, 'reason', 'maintenance_config has no row');
  end if;

  if not cfg.enabled then
    return jsonb_build_object('ok', true, 'enabled', false);
  end if;

  -- مش بنستنى ورا التطبيق: لو الجدول مقفول بنسيبه لبكرة
  perform set_config('lock_timeout', '5s', true);
  v_batch := greatest(coalesce(cfg.batch_size, 5000), 100);

  for v_rec in
    select t.table_name,
           coalesce(t.time_column, public.maintenance_time_column(t.table_name)) as tcol,
           t.retention_days
    from public.maintenance_tables t
    where t.enabled
      and t.retention_days is not null
    order by t.table_name
  loop
    -- عمود وقت نقدر نرتب بيه
    if v_rec.tcol is null then
      insert into public.maintenance_audit (outcome, table_name, detail)
      values ('retention_skipped', v_rec.table_name,
              'no timestamp column found; set maintenance_tables.time_column for this table');
      continue;
    end if;

    -- أبدًا مش بنلمس جداول المحل والفرع والمنيو والموظفين والأجهزة
    if public.maintenance_is_protected(v_rec.table_name) then
      insert into public.maintenance_audit (outcome, table_name, detail)
      values ('retention_refused', v_rec.table_name,
              'table name matches the protected list');
      continue;
    end if;

    v_cutoff := now() - make_interval(days => v_rec.retention_days);
    v_table  := 0;
    v_err    := null;

    loop
      v_rows := -1;
      begin
        execute format(
          'with victims as (
             select ctid from public.%1$I
             where %2$I < $1
             order by %2$I
             limit $2
           )
           delete from public.%1$I t using victims v where t.ctid = v.ctid',
          v_rec.table_name, v_rec.tcol)
          using v_cutoff, v_batch;
        get diagnostics v_rows = row_count;
      exception when others then
        v_err  := sqlerrm;
        v_rows := -1;
      end;

      exit when v_rows < 0;   -- فشل الحذف: بنسيب الجدول زي ما هو
      exit when v_rows = 0;
      v_table := v_table + v_rows;
    end loop;

    if v_err is not null then
      insert into public.maintenance_audit (outcome, table_name, rows_deleted, detail)
      values ('retention_failed', v_rec.table_name, nullif(v_table, 0),
              'delete failed, table left alone: ' || v_err);
      continue;
    end if;

    if v_table > 0 then
      begin
        execute format('analyze public.%I', v_rec.table_name);
      exception when others then
        null;
      end;
    end if;

    v_total  := v_total + v_table;
    v_tables := v_tables || jsonb_build_object(
      'table', v_rec.table_name,
      'days', v_rec.retention_days,
      'cutoff', to_char(v_cutoff, 'YYYY-MM-DD'),
      'rows_deleted', v_table);

    insert into public.maintenance_audit (outcome, table_name, rows_deleted, detail)
    values (case when v_table > 0 then 'retention' else 'retention_nothing' end,
            v_rec.table_name, v_table,
            format('deleted %s row(s) older than %s days (cutoff %s)',
                   v_table, v_rec.retention_days, to_char(v_cutoff, 'YYYY-MM-DD')));
  end loop;

  return jsonb_build_object(
    'ok', true,
    'rows_deleted', v_total,
    'tables', v_tables);
end
$function$;

revoke all on function public.run_retention_cleanup() from public;
grant execute on function public.run_retention_cleanup() to service_role;

-- ----------------------------------------------------------------------------
-- 4) التشغيل اليومي 02:25 (بعد التنظيف بالحجم 02:15 والتجميع 02:20)
--
-- المهمتين التانيين (التنظيف بالحجم والتجميع) كانوا موجودين في المشروع الشغال
-- بس ومش في أي ملف، فإعادة بناء المشروع من الملفات كانت بتطلّع قاعدة من غير
-- التنظيف اليومي. بيتعملوا هنا لو مش موجودين، وما بيتغيّروش لو موجودين.
-- ----------------------------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    if not exists (select 1 from cron.job where jobname = 'storage-cleanup-daily') then
      perform cron.schedule('storage-cleanup-daily', '15 2 * * *',
                            'select public.run_storage_cleanup();');
    end if;

    if not exists (select 1 from cron.job where jobname = 'egsoft-rollup-old-hours') then
      perform cron.schedule('egsoft-rollup-old-hours', '20 2 * * *',
                            'select public.rollup_old_hours(120)');
    end if;

    if exists (select 1 from cron.job where jobname = 'egsoft-retention-daily') then
      perform cron.alter_job((select jobid from cron.job where jobname = 'egsoft-retention-daily'),
                             schedule => '25 2 * * *',
                             command  => 'select public.run_retention_cleanup();');
    else
      perform cron.schedule('egsoft-retention-daily', '25 2 * * *',
                            'select public.run_retention_cleanup();');
    end if;
  end if;
end
$$;

commit;



-- ============================================================================
-- [20/36] egsoft-dashboard-menu-orders.sql
-- طلبات المنيو (دليفري/تيك أواي) من كود QR
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — طلبات المنيو (دليفري وتيك أواي) من كود QR
-- ملف تكميلي. بيتنفّذ بعد egsoft-dashboard-menu-push.sql (12) و
-- egsoft-dashboard-table-ordering.sql (10) وegsoft-dashboard-table-orders.sql (9)
-- وegsoft-dashboard-retention.sql (19).
-- آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) أرقام المطعم اللي بتظهر للعميل: branches.contact_mobile / contact_landline،
--      وpush_branch_contacts: التطبيق بيرفعهم من إدارة المنيو
--   2) مدة الطلب ومدة الرد: branches.menu_order_ttl_seconds (10 دقايق) و
--      branches.menu_order_response_minutes (5 دقايق)
--   3) menu_orders: الطلب اللي العميل بعته من صفحة المنيو
--   4) menu_order_status_log: ورقة الحالة اللي بتفضل بعد ما الطلب يتمسح
--   5) public_menu_order: صفحة المنيو للطلب (منيو + أرقام + أنواع الطلب)
--   6) submit_menu_order وmenu_order_status
--   7) claim_next_menu_order وdecide_menu_order وrelease_menu_order
--   8) purge_menu_orders
--
-- القواعد اللي الملف ده موجود عشانها:
--   • السعر والاسم بيتقروا من منيو الموقع، مش من اللي العميل بعته.
--   • الطلب بيتمسح من القاعدة أول ما الكاشير يقرر — قبول أو رفض. مفيش طلب
--     مقبول ومفيش بيانات عميل بتفضل على المشروع.
--   • اللي بيفضل بعد المسح ورقة حالة صغيرة (رقم المتابعة، الحالة، وقت الجاهزية،
--     رقم الفاتورة) من غير اسم ولا رقم ولا عنوان ولا أصناف، عشان صفحة العميل
--     تفضل شغالة بعد ما الطلب يتمسح. الورقة دي بتتشال لوحدها: التنظيف اليومي
--     بيرمي أي ورقة أقدم من يوم (maintenance_tables)، وأي ورقة عدّى وقتها
--     بتتمسح مع أول سؤال على الحالة.
--   • الاسم والرقم بيتسجلوا في قاعدة البرنامج عند الكاشير، مش هنا.
--   • لو الكاشير ما ردش في 5 دقايق، صفحة العميل بتقول للعميل يتصل بالمطعم،
--     وبتعرض الرقم اللي اترفع من إدارة المنيو.
--
-- اتنفّذ على المشروع الشغال يوم 2026-12-28. أي تغيير هنا لازم يتنفّذ على
-- المشروع كمان، والعكس.
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- 1) أرقام المطعم اللي بتظهر للعميل
--    الموبايل والأرضي اللي بيتكتبوا في إدارة المنيو في البرنامج. مالهمش أي
--    علاقة ببيانات العملاء: دول أرقام المحل نفسه.
-- ----------------------------------------------------------------------------
alter table public.branches add column if not exists contact_mobile text;
alter table public.branches add column if not exists contact_landline text;

comment on column public.branches.contact_mobile is
  'رقم موبايل المطعم اللي بيتعرض للعميل في صفحة طلب المنيو. بيرفع من إدارة المنيو في البرنامج.';
comment on column public.branches.contact_landline is
  'رقم أرضي المطعم اللي بيتعرض للعميل في صفحة طلب المنيو. بيرفع من إدارة المنيو في البرنامج.';

-- ----------------------------------------------------------------------------
-- 2) مدد الطلب والرد
-- ----------------------------------------------------------------------------
alter table public.branches
  add column if not exists menu_order_ttl_seconds integer not null default 600;
alter table public.branches
  add column if not exists menu_order_response_minutes integer not null default 5;

comment on column public.branches.menu_order_ttl_seconds is
  'المدة اللي طلب المنيو بيفضل فيها مستني الكاشير قبل ما يتقفل (10 دقايق).';
comment on column public.branches.menu_order_response_minutes is
  'بعد كام دقيقة من غير رد الكاشير صفحة العميل تقوله يتصل بالمطعم (5 دقايق).';

-- ----------------------------------------------------------------------------
-- 3) الطلبات
--    نفس فكرة table_orders، بس للدليفري والتيك أواي، وفيه بيانات العميل
--    اللي بتوصل الكاشير — والصف ده بيتمسح أول ما القرار يتاخد.
-- ----------------------------------------------------------------------------
create table if not exists public.menu_orders (
  id               uuid primary key default gen_random_uuid(),
  branch_id        uuid not null references public.branches (id) on delete cascade,
  client_key       text not null,
  kind             text not null check (kind in ('delivery', 'takeaway')),
  status           text not null default 'pending'
                     check (status in ('pending', 'accepted', 'refused', 'expired')),
  customer_name    text not null,
  customer_phone   text not null,
  customer_address text,
  items            jsonb not null,
  lines_count      integer not null,
  units_count      integer not null,
  subtotal         numeric(12, 2) not null default 0,
  service_amount   numeric(12, 2) not null default 0,
  tax_amount       numeric(12, 2) not null default 0,
  total            numeric(12, 2) not null,
  currency         text not null,
  note             text,
  app_order_no     text,
  ready_minutes    integer,
  refuse_code      text,
  refuse_reason    text,
  ip_hash          text,
  created_at       timestamptz not null default now(),
  expires_at       timestamptz not null,
  claimed_at       timestamptz,
  claimed_by       text,
  decided_at       timestamptz
);

create index if not exists menu_orders_pending_idx
  on public.menu_orders (branch_id, created_at) where status = 'pending';
create index if not exists menu_orders_phone_idx
  on public.menu_orders (branch_id, customer_phone, created_at desc);

alter table public.menu_orders enable row level security;
revoke all on public.menu_orders from anon, authenticated;
grant all on public.menu_orders to service_role;

comment on table public.menu_orders is
  'طلبات المنيو (دليفري/تيك أواي) من كود QR. الصف بيتمسح أول ما الكاشير يقرر، ومفيش طلب مقبول بيفضل هنا.';

-- ----------------------------------------------------------------------------
-- 4) ورقة الحالة اللي بتفضل بعد المسح
--    من غير اسم ولا رقم ولا عنوان ولا أصناف: رقم المتابعة والحالة ووقت
--    الجاهزية ورقم الفاتورة بس. دي اللي بتخلي صفحة العميل تكمل بعد ما الطلب
--    يتمسح، وبتتشال لوحدها.
-- ----------------------------------------------------------------------------
create table if not exists public.menu_order_status_log (
  order_id      uuid primary key,
  client_key    text not null,
  branch_id     uuid not null references public.branches (id) on delete cascade,
  kind          text not null,
  status        text not null check (status in ('accepted', 'refused')),
  total         numeric(12, 2),
  currency      text,
  app_order_no  text,
  ready_minutes integer,
  ready_at      timestamptz,
  refuse_code   text,
  created_at    timestamptz not null default now(),
  decided_at    timestamptz not null default now(),
  expires_at    timestamptz not null
);

create index if not exists menu_order_status_log_expiry_idx
  on public.menu_order_status_log (expires_at);

alter table public.menu_order_status_log enable row level security;
revoke all on public.menu_order_status_log from anon, authenticated;
grant all on public.menu_order_status_log to service_role;

comment on table public.menu_order_status_log is
  'حالة طلب منيو بعد ما الطلب نفسه يتمسح: رقم المتابعة والحالة ووقت الجاهزية ورقم الفاتورة، من غير أي بيانات عميل. بتتمسح لوحدها.';

-- التنظيف اليومي (نفس ماكينة egsoft-dashboard-retention.sql): أي ورقة أقدم من
-- يوم بتتمسح، وأي طلب لسه مستني وعدّى عليه يومين بيتقفل ويتمسح.
insert into public.maintenance_tables (table_name, time_column, retention_days, notes)
values ('menu_order_status_log', 'decided_at', 1, 'menu order status stub after the order row is deleted')
on conflict (table_name) do update
  set time_column    = coalesce(maintenance_tables.time_column, excluded.time_column),
      retention_days = coalesce(maintenance_tables.retention_days, excluded.retention_days);

insert into public.maintenance_tables (table_name, time_column, retention_days, notes)
values ('menu_orders', 'created_at', 2, 'menu orders left behind with no decision')
on conflict (table_name) do update
  set time_column    = coalesce(maintenance_tables.time_column, excluded.time_column),
      retention_days = coalesce(maintenance_tables.retention_days, excluded.retention_days);

-- ----------------------------------------------------------------------------
-- 5) أرقام المطعم من التطبيق
--    نفس عقد باقي دوال الرفع: رقم الفرع ومفتاحه، والجهاز المعتمد.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.push_branch_contacts بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'push_branch_contacts'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.push_branch_contacts(p_branch_id uuid, p_ingest_key text, p_mobile text default null, p_landline text default null, p_machine_id text default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_branch public.branches;
  v_mobile text := nullif(left(regexp_replace(coalesce(p_mobile, ''), '[^0-9+]', '', 'g'), 20), '');
  v_land   text := nullif(left(regexp_replace(coalesce(p_landline, ''), '[^0-9+]', '', 'g'), 20), '');
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  update public.branches
     set contact_mobile   = v_mobile,
         contact_landline = v_land
   where id = v_branch.id;

  return jsonb_build_object('ok', true, 'contact_mobile', v_mobile, 'contact_landline', v_land);
end;
$function$;

-- نفس عقد باقي دوال الرفع: التطبيق بيناديها بالمفتاح المنشور (anon)، زي push_menu
-- والفرق إن الـgrant هنا كان ناقص، فالموقع كان بيرد 401 «permission denied for
-- function» والتطبيق يقول «المشروع رفض المفتاح».
revoke all on function public.push_branch_contacts(uuid, text, text, text, text) from public;
grant execute on function public.push_branch_contacts(uuid, text, text, text, text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 6) صفحة المنيو للطلب
--    نفس منيو الطاولة (أرقام الأصناف والنسب) وزيه أرقام المطعم وأنواع الطلب.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.public_menu_order بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'public_menu_order'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.public_menu_order(p_slug text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_ip     text := public.request_ip();
  v_branch public.branches;
  v_menu   public.menus;
  v_shop   public.shops;
begin
  if not public.public_request_allowed(v_ip, 'menu_order') then
    return jsonb_build_object('ok', false, 'error', 'محاولات كتير. استنى دقيقة وجرّب تاني.');
  end if;

  select * into v_branch from public.branches b where b.menu_slug = lower(trim(coalesce(p_slug, '')));
  if not found then
    return jsonb_build_object('ok', false, 'error', 'الرابط ده مش شغال.');
  end if;

  select * into v_menu from public.menus m where m.branch_id = v_branch.id;
  if not found or not v_menu.is_published then
    return jsonb_build_object('ok', false, 'error', 'المنيو مش متاح دلوقتي، فمفيش طلبات بتتبعت.');
  end if;

  select * into v_shop from public.shops s where s.id = v_branch.shop_id;

  return jsonb_build_object(
    'ok', true,
    'revision', v_menu.menu_revision,
    'updated_at', coalesce(v_menu.source_updated_at, v_menu.received_at),
    'currency', v_menu.currency,
    'note', v_menu.note,
    'shop_name', v_shop.name,
    'branch_name', v_branch.name,
    'contact_mobile', v_branch.contact_mobile,
    'contact_landline', v_branch.contact_landline,
    'response_minutes', greatest(1, coalesce(v_branch.menu_order_response_minutes, 5)),
    'ttl_seconds', greatest(60, coalesce(v_branch.menu_order_ttl_seconds, 600)),
    'kinds', jsonb_build_array('delivery', 'takeaway'),
    'categories', public.table_menu(v_branch.id)
  );
end;
$function$;

revoke all on function public.public_menu_order(text) from public;
grant execute on function public.public_menu_order(text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 7) إرسال الطلب
--    الاسم والرقم بيتحققوا هنا، والعنوان مطلوب للدليفري بس. الأسعار من منيو
--    الموقع، والإجمالي اللي العميل شافه بيتطابق وإلا بنرجّعه للأسعار الجديدة.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.submit_menu_order بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','jsonb','text','text','text','text','text','numeric'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'submit_menu_order'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.submit_menu_order(p_slug text, p_items jsonb, p_kind text, p_name text, p_phone text, p_address text default null, p_note text default null, p_expected_total numeric default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_ip        text := public.request_ip();
  v_branch    public.branches;
  v_menu      public.menus;
  v_shop      public.shops;
  v_kind      text := lower(trim(coalesce(p_kind, '')));
  v_name      text := nullif(trim(coalesce(p_name, '')), '');
  v_phone     text := coalesce(p_phone, '');
  v_address   text := nullif(left(trim(coalesce(p_address, '')), 300), '');
  v_note      text := nullif(left(trim(coalesce(p_note, '')), 200), '');
  v_line      jsonb;
  v_item      public.menu_items;
  v_variant   public.menu_variants;
  v_qty       integer;
  v_price     numeric(12, 2);
  v_subtotal  numeric(12, 2) := 0;
  v_service   numeric(12, 2) := 0;
  v_tax       numeric(12, 2) := 0;
  v_total     numeric(12, 2) := 0;
  v_lines     integer := 0;
  v_units     integer := 0;
  v_items     jsonb := '[]'::jsonb;
  v_vname     text;
  v_line_note text;
  v_srate     numeric(6, 2);
  v_trate     numeric(6, 2);
  v_key       text;
  v_order     uuid;
  v_ttl       integer;
  v_pending   integer;
begin
  -- الرقم زي ما العميل كتبه: أرقام عربية أو هندية على كيبورد الموبايل، بمسافات
  -- أو شرطات أو أقواس، و+20 أو 0020. بنحوّله لصيغة واحدة (01xxxxxxxxx) قبل
  -- التحقق، فالرفض يبقى للحاجة اللي مش رقم فعلاً.
  v_phone := translate(v_phone, '٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹', '01234567890123456789');
  v_phone := regexp_replace(v_phone, '[^0-9]', '', 'g');
  if left(v_phone, 4) = '0020' then
    v_phone := '0' || substr(v_phone, 5);
  elsif left(v_phone, 2) = '20' and length(v_phone) = 12 then
    v_phone := '0' || substr(v_phone, 3);
  end if;

  if v_kind not in ('delivery', 'takeaway') then
    return jsonb_build_object('ok', false, 'error', 'اختار دليفري ولا تيك أواي.');
  end if;

  if v_name is null or length(v_name) < 2 or length(v_name) > 80 then
    return jsonb_build_object('ok', false, 'error', 'اكتب الاسم (حرفين على الأقل).');
  end if;

  if length(v_phone) < 8 or length(v_phone) > 15 then
    return jsonb_build_object('ok', false, 'error', 'رقم الموبايل مش مظبوط.');
  end if;

  if v_kind = 'delivery' and (v_address is null or length(v_address) < 8) then
    return jsonb_build_object('ok', false, 'error', 'الدليفري محتاج عنوان واضح.');
  end if;

  if v_kind = 'takeaway' then
    v_address := null;
  end if;

  -- الحجم: الطلب كله مش أكبر من 8 كيلوبايت، 40 سطر، 60 وحدة
  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'الطلب فاضي.');
  end if;

  if length(p_items::text) > 8000 then
    return jsonb_build_object('ok', false, 'error', 'الطلب كبير أوي.');
  end if;

  if jsonb_array_length(p_items) = 0 or jsonb_array_length(p_items) > 40 then
    return jsonb_build_object('ok', false, 'error', 'عدد الأصناف في الطلب مش مظبوط.');
  end if;

  -- الحدود: لكل عنوان، ولكل رقم، ولكل فرع
  if not public.rate_ok('ip:' || v_ip, 'menu_order_submit', 8, 600) then
    return jsonb_build_object('ok', false, 'error', 'بعتنالنا طلبات كتير من الجهاز ده. استنى شوية وجرّب تاني.');
  end if;

  if not public.rate_ok('ph:' || v_phone, 'menu_order_phone', 4, 3600) then
    return jsonb_build_object('ok', false, 'error', 'الرقم ده بعت طلبات كتير. استنى شوية أو كلّم المطعم.');
  end if;

  select * into v_branch from public.branches b where b.menu_slug = lower(trim(coalesce(p_slug, '')));
  if not found then
    return jsonb_build_object('ok', false, 'error', 'الرابط ده مش شغال.');
  end if;

  select * into v_menu from public.menus m where m.branch_id = v_branch.id;
  if not found or not v_menu.is_published then
    return jsonb_build_object('ok', false, 'error', 'المنيو مش متاح دلوقتي.');
  end if;

  if not public.rate_ok('br:' || v_branch.id::text, 'menu_order_branch', 40, 3600) then
    return jsonb_build_object('ok', false, 'error', 'الفرع مستلم طلبات كتير دلوقتي. جرّب بعد شوية.');
  end if;

  -- طلبين مستنيين بالكتير على نفس الرقم
  select count(*) into v_pending
  from public.menu_orders o
  where o.branch_id = v_branch.id
    and o.customer_phone = v_phone
    and o.status = 'pending'
    and o.expires_at > now();

  if v_pending >= 2 then
    return jsonb_build_object('ok', false, 'error', 'فيه طلب مستني الرد على الرقم ده. استنى الكاشير أو كلّم المطعم.');
  end if;

  for v_line in select * from jsonb_array_elements(p_items) loop
    select * into v_item
    from public.menu_items i
    where i.branch_id = v_branch.id
      and i.item_id = trim(coalesce(v_line ->> 'item_id', ''));

    if not found or not v_item.available then
      return jsonb_build_object('ok', false, 'error', 'صنف في الطلب مش متاح دلوقتي. حدّث المنيو وجرّب تاني.');
    end if;

    v_qty := coalesce((v_line ->> 'qty')::integer, 0);
    if v_qty < 1 or v_qty > 20 then
      return jsonb_build_object('ok', false, 'error', 'الكمية مش مظبوطة.');
    end if;

    v_units := v_units + v_qty;
    if v_units > 60 then
      return jsonb_build_object('ok', false, 'error', 'الطلب كبير أوي. اطلب على مرتين.');
    end if;

    v_price := v_item.price;
    v_vname := null;

    if nullif(trim(coalesce(v_line ->> 'variant_id', '')), '') is not null then
      select * into v_variant
      from public.menu_variants v
      where v.branch_id = v_branch.id
        and v.item_id = v_item.item_id
        and v.variant_id = trim(v_line ->> 'variant_id');

      if not found or not v_variant.available then
        return jsonb_build_object('ok', false, 'error', 'الحجم اللي اخترته مش متاح. حدّث المنيو وجرّب تاني.');
      end if;

      v_price := v_variant.price;
      v_vname := v_variant.name;
    end if;

    v_line_note := nullif(left(trim(coalesce(v_line ->> 'note', '')), 120), '');
    v_srate := coalesce(v_item.service_rate, 0);
    v_trate := coalesce(v_item.tax_rate, 0);

    v_subtotal := v_subtotal + (v_price * v_qty);
    v_service := v_service + round(v_price * v_qty * v_srate / 100, 2);
    v_tax := v_tax + round(v_price * v_qty * v_trate / 100, 2);
    v_lines := v_lines + 1;

    v_items := v_items || jsonb_build_array(jsonb_build_object(
      'item_id', v_item.item_id,
      'variant_id', v_variant.variant_id,
      'name', v_item.name,
      'variant_name', v_vname,
      'qty', v_qty,
      'price', v_price,
      'line_total', v_price * v_qty,
      'note', v_line_note,
      'service_rate', v_srate,
      'tax_rate', v_trate
    ));
  end loop;

  if v_lines = 0 then
    return jsonb_build_object('ok', false, 'error', 'الطلب فاضي.');
  end if;

  v_total := v_subtotal + v_service + v_tax;

  if p_expected_total is not null and abs(v_total - p_expected_total) > 0.01 then
    return jsonb_build_object(
      'ok', false,
      'price_changed', true,
      'total', v_total,
      'service_amount', v_service,
      'tax_amount', v_tax,
      'error', 'الأسعار اتغيّرت. راجع الطلب وجرّب تاني.'
    );
  end if;

  v_key := replace(gen_random_uuid()::text, '-', '')
           || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  v_ttl := greatest(60, coalesce(v_branch.menu_order_ttl_seconds, 600));

  insert into public.menu_orders (
    branch_id, client_key, kind, customer_name, customer_phone, customer_address,
    items, lines_count, units_count, subtotal, service_amount, tax_amount,
    total, currency, note, ip_hash, expires_at
  )
  values (
    v_branch.id, v_key, v_kind, v_name, v_phone, v_address,
    v_items, v_lines, v_units, v_subtotal, v_service, v_tax,
    v_total, v_menu.currency, v_note,
    encode(extensions.digest(coalesce(v_ip, 'unknown'), 'sha256'), 'hex'),
    now() + make_interval(secs => v_ttl)
  )
  returning id into v_order;

  select * into v_shop from public.shops s where s.id = v_branch.shop_id;

  return jsonb_build_object(
    'ok', true,
    'order_id', v_order,
    'client_key', v_key,
    'kind', v_kind,
    'total', v_total,
    'service_amount', v_service,
    'tax_amount', v_tax,
    'currency', v_menu.currency,
    'expires_at', now() + make_interval(secs => v_ttl),
    'shop_name', v_shop.name,
    'branch_name', v_branch.name,
    'contact_mobile', v_branch.contact_mobile,
    'contact_landline', v_branch.contact_landline,
    'response_minutes', greatest(1, coalesce(v_branch.menu_order_response_minutes, 5))
  );
end;
$function$;

revoke all on function public.submit_menu_order(text, jsonb, text, text, text, text, text, numeric) from public;
grant execute on function public.submit_menu_order(text, jsonb, text, text, text, text, text, numeric) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 8) حالة الطلب للعميل
--    الأول من الطلب نفسه (لسه مستني)، وبعد المسح من ورقة الحالة.
--    وبيتشال أي ورقة عدّى وقتها مع السؤال نفسه.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.menu_order_status بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'menu_order_status'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.menu_order_status(p_order_id uuid, p_client_key text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_ip    text := public.request_ip();
  v_order public.menu_orders;
  v_log   public.menu_order_status_log;
  v_left  integer;
begin
  if not public.rate_ok('ip:' || v_ip, 'menu_order_status', 240, 60) then
    return jsonb_build_object('ok', false, 'error', 'محاولات كتير.');
  end if;

  delete from public.menu_order_status_log l
   where l.order_id = p_order_id
     and l.client_key = coalesce(p_client_key, '')
     and l.expires_at < now();

  update public.menu_orders o
     set status = 'expired', decided_at = now()
   where o.id = p_order_id
     and o.status = 'pending'
     and o.expires_at < now();

  select * into v_order
  from public.menu_orders o
  where o.id = p_order_id
    and o.client_key = coalesce(p_client_key, '');

  if found then
    return jsonb_build_object(
      'ok', true,
      'status', v_order.status,
      'kind', v_order.kind,
      'total', v_order.total,
      'currency', v_order.currency,
      'created_at', v_order.created_at,
      'expires_at', v_order.expires_at,
      'decided_at', v_order.decided_at
    );
  end if;

  select * into v_log
  from public.menu_order_status_log l
  where l.order_id = p_order_id
    and l.client_key = coalesce(p_client_key, '');

  if not found then
    return jsonb_build_object('ok', false);
  end if;

  v_left := case when v_log.ready_at is null then null
                 else greatest(0, ceil(extract(epoch from (v_log.ready_at - now())) / 60)::integer) end;

  return jsonb_build_object(
    'ok', true,
    'status', v_log.status,
    'kind', v_log.kind,
    'total', v_log.total,
    'currency', v_log.currency,
    'app_order_no', v_log.app_order_no,
    'ready_minutes', v_log.ready_minutes,
    'ready_at', v_log.ready_at,
    'ready_left_minutes', v_left,
    'refuse_code', v_log.refuse_code,
    'created_at', v_log.created_at,
    'decided_at', v_log.decided_at
  );
end;
$function$;

revoke all on function public.menu_order_status(uuid, text) from public;
grant execute on function public.menu_order_status(uuid, text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 9) التطبيق بيسأل عن الطلب المستني
--    نفس منطق طلبات الطاولات: الطلبات اللي فات وقتها بتتقفل، والطلب اللي
--    جهاز سابه من غير قرار بيرجع للطابور بعد 90 ثانية.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.claim_next_menu_order بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'claim_next_menu_order'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.claim_next_menu_order(p_branch_id uuid, p_ingest_key text, p_device_id text default null, p_machine_id text default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_branch  public.branches;
  v_order   public.menu_orders;
  v_pending integer;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  update public.menu_orders o
     set status = 'expired', decided_at = now()
   where o.branch_id = v_branch.id
     and o.status = 'pending'
     and o.expires_at < now();

  select * into v_order
  from public.menu_orders o
  where o.branch_id = v_branch.id
    and o.status = 'pending'
    and o.expires_at > now()
    and (o.claimed_at is null or o.claimed_at < now() - interval '90 seconds')
  order by o.created_at
  limit 1
  for update skip locked;

  if not found then
    select count(*) into v_pending
    from public.menu_orders o
    where o.branch_id = v_branch.id and o.status = 'pending' and o.expires_at > now();

    return jsonb_build_object('ok', true, 'order', null, 'pending_count', coalesce(v_pending, 0));
  end if;

  update public.menu_orders
     set claimed_at = now(), claimed_by = nullif(trim(coalesce(p_device_id, '')), '')
   where id = v_order.id;

  select count(*) into v_pending
  from public.menu_orders o
  where o.branch_id = v_branch.id and o.status = 'pending' and o.expires_at > now();

  return jsonb_build_object(
    'ok', true,
    'pending_count', coalesce(v_pending, 0),
    'order', jsonb_build_object(
      'id', v_order.id,
      'kind', v_order.kind,
      'customer_name', v_order.customer_name,
      'customer_phone', v_order.customer_phone,
      'customer_address', v_order.customer_address,
      'items', v_order.items,
      'lines_count', v_order.lines_count,
      'units_count', v_order.units_count,
      'subtotal', v_order.subtotal,
      'service_amount', coalesce(v_order.service_amount, 0),
      'tax_amount', coalesce(v_order.tax_amount, 0),
      'total', v_order.total,
      'currency', v_order.currency,
      'note', v_order.note,
      'created_at', v_order.created_at,
      'expires_at', v_order.expires_at
    )
  );
end;
$function$;

revoke all on function public.claim_next_menu_order(uuid, text, text, text) from public;
grant execute on function public.claim_next_menu_order(uuid, text, text, text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 10) القرار
--     القبول محتاج رقم الفاتورة من التطبيق ووقت الجاهزية. القرار بيكتب ورقة
--     الحالة ويمسح الطلب — الاتنين في نفس المعاملة، فمفيش طلب مقبول بيفضل.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.decide_menu_order بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','uuid','boolean','text','integer','text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'decide_menu_order'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.decide_menu_order(p_branch_id uuid, p_ingest_key text, p_order_id uuid, p_accept boolean, p_app_order_no text default null, p_ready_minutes integer default null, p_refuse_code text default null, p_refuse_reason text default null, p_machine_id text default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_branch public.branches;
  v_order  public.menu_orders;
  v_log    public.menu_order_status_log;
  v_code   text := lower(trim(coalesce(p_refuse_code, 'other')));
  v_note   text := nullif(left(trim(coalesce(p_refuse_reason, '')), 200), '');
  v_ready  integer := greatest(0, least(coalesce(p_ready_minutes, 30), 240));
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  select * into v_order
  from public.menu_orders o
  where o.id = p_order_id and o.branch_id = v_branch.id
  for update;

  -- الطلب مش موجود: يا إما اتقرر قبله (والورقة موجودة)، يا إما اتقفل بالوقت.
  if not found then
    select * into v_log from public.menu_order_status_log l where l.order_id = p_order_id;

    if found then
      return jsonb_build_object('ok', true, 'already', true, 'status', v_log.status);
    end if;

    return jsonb_build_object('ok', false, 'error', 'الطلب مش موجود. يمكن وقته خلص أو اتمسح.');
  end if;

  if v_order.status <> 'pending' then
    return jsonb_build_object('ok', false, 'error', 'الطلب ده اتقرر خلاص.', 'status', v_order.status);
  end if;

  if v_order.expires_at < now() then
    update public.menu_orders set status = 'expired', decided_at = now() where id = v_order.id;
    return jsonb_build_object('ok', false, 'error', 'وقت الطلب فات.', 'status', 'expired');
  end if;

  if p_accept then
    if nullif(trim(coalesce(p_app_order_no, '')), '') is null then
      return jsonb_build_object('ok', false, 'error', 'رقم الأوردر في التطبيق مطلوب مع القبول.');
    end if;

    insert into public.menu_order_status_log (
      order_id, client_key, branch_id, kind, status, total, currency,
      app_order_no, ready_minutes, ready_at, created_at, decided_at, expires_at
    )
    values (
      v_order.id, v_order.client_key, v_order.branch_id, v_order.kind, 'accepted', v_order.total, v_order.currency,
      trim(p_app_order_no), v_ready, now() + make_interval(mins => v_ready),
      v_order.created_at, now(), now() + interval '3 hours'
    )
    on conflict (order_id) do update set
      status        = excluded.status,
      app_order_no  = excluded.app_order_no,
      ready_minutes = excluded.ready_minutes,
      ready_at      = excluded.ready_at,
      decided_at    = excluded.decided_at,
      expires_at    = excluded.expires_at;

    delete from public.menu_orders where id = v_order.id;

    return jsonb_build_object('ok', true, 'status', 'accepted', 'app_order_no', trim(p_app_order_no), 'ready_minutes', v_ready, 'deleted', true);
  end if;

  v_code := case v_code
              when 'sold_out'     then 'sold_out'
              when 'closed'       then 'closed'
              when 'duplicate'    then 'duplicate'
              when 'outside_area' then 'outside_area'
              else 'other'
            end;

  insert into public.menu_order_status_log (
    order_id, client_key, branch_id, kind, status, total, currency,
    refuse_code, created_at, decided_at, expires_at
  )
  values (
    v_order.id, v_order.client_key, v_order.branch_id, v_order.kind, 'refused', v_order.total, v_order.currency,
    v_code, v_order.created_at, now(), now() + interval '3 hours'
  )
  on conflict (order_id) do update set
    status      = excluded.status,
    refuse_code = excluded.refuse_code,
    decided_at  = excluded.decided_at,
    expires_at  = excluded.expires_at;

  delete from public.menu_orders where id = v_order.id;

  return jsonb_build_object('ok', true, 'status', 'refused', 'refuse_code', v_code, 'deleted', true);
end;
$function$;

revoke all on function public.decide_menu_order(uuid, text, uuid, boolean, text, integer, text, text, text) from public;
grant execute on function public.decide_menu_order(uuid, text, uuid, boolean, text, integer, text, text, text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 11) إرجاع الطلب للطابور
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.release_menu_order بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','uuid','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'release_menu_order'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.release_menu_order(p_branch_id uuid, p_ingest_key text, p_order_id uuid, p_machine_id text default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_branch public.branches;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  update public.menu_orders
     set claimed_at = null, claimed_by = null
   where id = p_order_id and branch_id = v_branch.id and status = 'pending';

  return jsonb_build_object('ok', true);
end;
$function$;

revoke all on function public.release_menu_order(uuid, text, uuid, text) from public;
grant execute on function public.release_menu_order(uuid, text, uuid, text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 12) تنظيف الطلبات
--     التنظيف اليومي (retention) بيشيل الورق القديم، والدالة دي بتشيل اللي
--     وقته خلص على طول وبتنضف سجل المحاولات.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.purge_menu_orders بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'purge_menu_orders'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.purge_menu_orders()
 returns integer
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_deleted integer := 0;
  v_gone    integer;
begin
  with gone as (
    delete from public.menu_orders o
    where (o.status = 'pending' and o.expires_at < now() - interval '1 day')
       or (o.status <> 'pending' and o.decided_at < now() - interval '1 day')
    returning 1
  )
  select count(*) into v_gone from gone;
  v_deleted := v_deleted + coalesce(v_gone, 0);

  with gone as (
    delete from public.menu_order_status_log l where l.expires_at < now()
    returning 1
  )
  select count(*) into v_gone from gone;
  v_deleted := v_deleted + coalesce(v_gone, 0);

  delete from public.public_requests where at < now() - interval '1 day';

  return v_deleted;
end;
$function$;

revoke all on function public.purge_menu_orders() from public, anon, authenticated;
grant execute on function public.purge_menu_orders() to service_role;

commit;



-- ============================================================================
-- [21/36] egsoft-dashboard-menu-order-charges.sql
-- خدمة وضريبة طلبات المنيو بنسب كل نوع طلب
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — الخدمة والضريبة لطلبات المنيو (دليفري/تيك أواي)
-- ملف تكميلي. بيتنفّذ بعد egsoft-dashboard-menu-orders.sql (20).
-- آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) أربع نسب على كل صنف في منيو الموقع: خدمة وضريبة للدليفري، وخدمة وضريبة
--      للتيك أواي (menu_items.delivery_service_rate / delivery_tax_rate /
--      takeaway_service_rate / takeaway_tax_rate).
--   2) push_menu بيستقبل النسب دي مع الصنف ويحفظها.
--   3) table_menu بترجّعها مع كل صنف، فصفحة المنيو تختار نسب نوع الطلب.
--   4) submit_menu_order بيحسب الخدمة والضريبة بنسب نوع الطلب اللي العميل اختاره.
--
-- القاعدة اللي الملف ده موجود عشانها:
--   • النسب بتيجي من إعدادات البرنامج (الخدمة والضريبة) لنوع الطلب ده بالظبط،
--     مش نسبة ثابتة في الكود ومش نسبة الصالة.
--   • الصنف اللي مفيش عليه نسبة (أو نسبته صفر) مابيظهرش له سطر خدمة ولا ضريبة،
--     لا في الصفحة ولا في الإجمالي.
--
-- اتنفّذ على المشروع الشغال يوم 2026-12-28. أي تغيير هنا لازم يتنفّذ على
-- المشروع كمان، والعكس.
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- 1) نسب نوع الطلب على كل صنف
-- ----------------------------------------------------------------------------
alter table public.menu_items add column if not exists delivery_service_rate numeric(6, 2) not null default 0;
alter table public.menu_items add column if not exists delivery_tax_rate     numeric(6, 2) not null default 0;
alter table public.menu_items add column if not exists takeaway_service_rate numeric(6, 2) not null default 0;
alter table public.menu_items add column if not exists takeaway_tax_rate     numeric(6, 2) not null default 0;

comment on column public.menu_items.delivery_service_rate is
  'نسبة الخدمة على الصنف في طلبات الدليفري، محسوبة في البرنامج من قواعد المطعم لنوع الطلب ده. صفر = مفيش خدمة.';
comment on column public.menu_items.delivery_tax_rate is
  'نسبة الضريبة على الصنف في طلبات الدليفري. صفر = مفيش ضريبة.';
comment on column public.menu_items.takeaway_service_rate is
  'نسبة الخدمة على الصنف في طلبات التيك أواي. صفر = مفيش خدمة.';
comment on column public.menu_items.takeaway_tax_rate is
  'نسبة الضريبة على الصنف في طلبات التيك أواي. صفر = مفيش ضريبة.';

-- ----------------------------------------------------------------------------
-- 2) رفع المنيو: النسب بتوصل مع الصنف
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.push_menu بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','jsonb','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'push_menu'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.push_menu(p_branch_id uuid, p_ingest_key text, p_menu jsonb, p_machine_id text default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_branch   public.branches;
  v_menu     jsonb := coalesce(p_menu, '{}'::jsonb);
  v_cur      text;
  v_src      timestamptz;
  v_revision bigint;
  v_cats     jsonb := case when jsonb_typeof(v_menu -> 'categories') = 'array' then v_menu -> 'categories' else '[]'::jsonb end;
  v_items    integer := 0;
  v_existing public.menus;
begin
  if p_branch_id is null or coalesce(p_ingest_key, '') = '' then
    raise exception 'branch_id و ingest_key مطلوبين';
  end if;

  select * into v_branch from public.branches b where b.id = p_branch_id and b.ingest_key = p_ingest_key;
  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  v_cur := upper(coalesce(nullif(v_menu ->> 'currency', ''), v_branch.currency));
  if v_cur <> v_branch.currency then
    raise exception 'العملة المرسلة (%) مش عملة الفرع (%)', v_cur, v_branch.currency;
  end if;

  v_src := nullif(v_menu ->> 'updated_at', '')::timestamptz;

  select * into v_existing from public.menus m where m.branch_id = v_branch.id;

  -- نسخة أقدم من اللي عندنا؟ بنتجاهلها بدل ما نرجّع المنيو لورا
  if found and v_src is not null and v_existing.source_updated_at is not null
     and v_src < v_existing.source_updated_at then
    return jsonb_build_object(
      'ok', true,
      'ignored', true,
      'reason', 'out_of_order',
      'revision', v_existing.menu_revision
    );
  end if;

  delete from public.menu_variants where branch_id = v_branch.id;
  delete from public.menu_items where branch_id = v_branch.id;
  delete from public.menu_categories where branch_id = v_branch.id;

  insert into public.menu_categories (branch_id, category_id, name, description, sort, available)
  select v_branch.id,
         coalesce(nullif(c ->> 'id', ''), md5(c::text)),
         coalesce(nullif(c ->> 'name', ''), 'قسم'),
         nullif(c ->> 'description', ''),
         coalesce(nullif(c ->> 'sort', '')::integer, 0),
         coalesce((c ->> 'available')::boolean, true)
  from jsonb_array_elements(v_cats) c
  on conflict (branch_id, category_id) do nothing;

  -- النسبة المرفوعة مع الصنف هي نسبة الخدمة/الضريبة اللي بتتطبق عليه في الصالة،
  -- محسوبة في البرنامج من قواعد المطعم. لو مش مرفوعة، صفر.
  insert into public.menu_items (branch_id, category_id, item_id, name, description, price, available, sort, image_url, service_rate, tax_rate, delivery_service_rate, delivery_tax_rate, takeaway_service_rate, takeaway_tax_rate)
  select v_branch.id,
         coalesce(nullif(c ->> 'id', ''), md5(c::text)),
         coalesce(nullif(i ->> 'id', ''), md5(i::text)),
         coalesce(nullif(i ->> 'name', ''), 'صنف'),
         nullif(i ->> 'description', ''),
         coalesce(nullif(i ->> 'price', '')::numeric, 0),
         coalesce((i ->> 'available')::boolean, true),
         coalesce(nullif(i ->> 'sort', '')::integer, 0),
         nullif(i ->> 'image_url', ''),
         coalesce(nullif(i ->> 'service_rate', '')::numeric, 0),
         coalesce(nullif(i ->> 'tax_rate', '')::numeric, 0),
         coalesce(nullif(i ->> 'delivery_service_rate', '')::numeric, 0),
         coalesce(nullif(i ->> 'delivery_tax_rate', '')::numeric, 0),
         coalesce(nullif(i ->> 'takeaway_service_rate', '')::numeric, 0),
         coalesce(nullif(i ->> 'takeaway_tax_rate', '')::numeric, 0)
  from jsonb_array_elements(v_cats) c
  cross join lateral jsonb_array_elements(case when jsonb_typeof(c -> 'items') = 'array' then c -> 'items' else '[]'::jsonb end) i
  on conflict (branch_id, item_id) do update set
    category_id  = excluded.category_id,
    name         = excluded.name,
    description  = excluded.description,
    price        = excluded.price,
    available    = excluded.available,
    sort         = excluded.sort,
    image_url    = excluded.image_url,
    service_rate = excluded.service_rate,
    tax_rate     = excluded.tax_rate,
    delivery_service_rate = excluded.delivery_service_rate,
    delivery_tax_rate     = excluded.delivery_tax_rate,
    takeaway_service_rate = excluded.takeaway_service_rate,
    takeaway_tax_rate     = excluded.takeaway_tax_rate;

  insert into public.menu_variants (branch_id, item_id, variant_id, name, price, sort, available)
  select v_branch.id,
         coalesce(nullif(i ->> 'id', ''), md5(i::text)),
         coalesce(nullif(v ->> 'id', ''), md5(v::text)),
         coalesce(nullif(v ->> 'name', ''), 'حجم'),
         coalesce(nullif(v ->> 'price', '')::numeric, 0),
         coalesce(nullif(v ->> 'sort', '')::integer, 0),
         coalesce((v ->> 'available')::boolean, true)
  from jsonb_array_elements(v_cats) c
  cross join lateral jsonb_array_elements(case when jsonb_typeof(c -> 'items') = 'array' then c -> 'items' else '[]'::jsonb end) i
  cross join lateral jsonb_array_elements(case when jsonb_typeof(i -> 'variants') = 'array' then i -> 'variants' else '[]'::jsonb end) v
  on conflict (branch_id, item_id, variant_id) do update set
    name      = excluded.name,
    price     = excluded.price,
    sort      = excluded.sort,
    available = excluded.available;

  select count(*) into v_items from public.menu_items mi where mi.branch_id = v_branch.id;

  insert into public.menus (branch_id, shop_id, menu_revision, currency, is_published, note, source_updated_at, received_at)
  values (v_branch.id, v_branch.shop_id, 1, v_cur, coalesce((v_menu ->> 'published')::boolean, true), nullif(v_menu ->> 'note', ''), v_src, now())
  on conflict (branch_id) do update set
    menu_revision     = public.menus.menu_revision + 1,
    currency          = excluded.currency,
    is_published      = excluded.is_published,
    note              = excluded.note,
    source_updated_at = coalesce(excluded.source_updated_at, public.menus.source_updated_at),
    received_at       = now()
  returning menu_revision into v_revision;

  return jsonb_build_object(
    'ok', true,
    'ignored', false,
    'revision', v_revision,
    'items_count', v_items,
    'received_at', now()
  );
end;
$function$;

-- ----------------------------------------------------------------------------
-- 3) منيو الفرع: كل صنف ومعاه نسب الأنواع التلاتة
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.table_menu بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'table_menu'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.table_menu(p_branch_id uuid)
 returns jsonb
 language sql
 stable
 security definer
 set search_path to ''
as $function$
  select coalesce(jsonb_agg(jsonb_build_object(
           'name', c.name,
           'description', c.description,
           'available', c.available,
           'items', coalesce((
             select jsonb_agg(jsonb_build_object(
                      'id', i.item_id,
                      'name', i.name,
                      'description', i.description,
                      'price', i.price,
                      'available', i.available,
                      'image_url', i.image_url,
                      'service_rate', coalesce(i.service_rate, 0),
                      'tax_rate', coalesce(i.tax_rate, 0),
                      'delivery_service_rate', coalesce(i.delivery_service_rate, 0),
                      'delivery_tax_rate', coalesce(i.delivery_tax_rate, 0),
                      'takeaway_service_rate', coalesce(i.takeaway_service_rate, 0),
                      'takeaway_tax_rate', coalesce(i.takeaway_tax_rate, 0),
                      'variants', coalesce((
                        select jsonb_agg(jsonb_build_object(
                                 'id', v.variant_id,
                                 'name', v.name,
                                 'price', v.price,
                                 'available', v.available
                               ) order by v.sort, v.name)
                        from public.menu_variants v
                        where v.branch_id = i.branch_id and v.item_id = i.item_id
                      ), '[]'::jsonb)
                    ) order by i.sort, i.name)
             from public.menu_items i
             where i.branch_id = c.branch_id and i.category_id = c.category_id
           ), '[]'::jsonb)
         ) order by c.sort, c.name), '[]'::jsonb)
  from public.menu_categories c
  where c.branch_id = p_branch_id
$function$;

-- ----------------------------------------------------------------------------
-- 4) إرسال طلب المنيو: النسب على حسب نوع الطلب
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.submit_menu_order بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','jsonb','text','text','text','text','text','numeric'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'submit_menu_order'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.submit_menu_order(p_slug text, p_items jsonb, p_kind text, p_name text, p_phone text, p_address text default null, p_note text default null, p_expected_total numeric default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_ip        text := public.request_ip();
  v_branch    public.branches;
  v_menu      public.menus;
  v_shop      public.shops;
  v_kind      text := lower(trim(coalesce(p_kind, '')));
  v_name      text := nullif(trim(coalesce(p_name, '')), '');
  v_phone     text := coalesce(p_phone, '');
  v_address   text := nullif(left(trim(coalesce(p_address, '')), 300), '');
  v_note      text := nullif(left(trim(coalesce(p_note, '')), 200), '');
  v_line      jsonb;
  v_item      public.menu_items;
  v_variant   public.menu_variants;
  v_qty       integer;
  v_price     numeric(12, 2);
  v_subtotal  numeric(12, 2) := 0;
  v_service   numeric(12, 2) := 0;
  v_tax       numeric(12, 2) := 0;
  v_total     numeric(12, 2) := 0;
  v_lines     integer := 0;
  v_units     integer := 0;
  v_items     jsonb := '[]'::jsonb;
  v_vname     text;
  v_line_note text;
  v_srate     numeric(6, 2);
  v_trate     numeric(6, 2);
  v_key       text;
  v_order     uuid;
  v_ttl       integer;
  v_pending   integer;
begin
  -- الرقم زي ما العميل كتبه: أرقام عربية أو هندية على كيبورد الموبايل، بمسافات
  -- أو شرطات أو أقواس، و+20 أو 0020. بنحوّله لصيغة واحدة (01xxxxxxxxx) قبل
  -- التحقق، فالرفض يبقى للحاجة اللي مش رقم فعلاً.
  v_phone := translate(v_phone, '٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹', '01234567890123456789');
  v_phone := regexp_replace(v_phone, '[^0-9]', '', 'g');
  if left(v_phone, 4) = '0020' then
    v_phone := '0' || substr(v_phone, 5);
  elsif left(v_phone, 2) = '20' and length(v_phone) = 12 then
    v_phone := '0' || substr(v_phone, 3);
  end if;

  if v_kind not in ('delivery', 'takeaway') then
    return jsonb_build_object('ok', false, 'error', 'اختار دليفري ولا تيك أواي.');
  end if;

  if v_name is null or length(v_name) < 2 or length(v_name) > 80 then
    return jsonb_build_object('ok', false, 'error', 'اكتب الاسم (حرفين على الأقل).');
  end if;

  if length(v_phone) < 8 or length(v_phone) > 15 then
    return jsonb_build_object('ok', false, 'error', 'رقم الموبايل مش مظبوط.');
  end if;

  if v_kind = 'delivery' and (v_address is null or length(v_address) < 8) then
    return jsonb_build_object('ok', false, 'error', 'الدليفري محتاج عنوان واضح.');
  end if;

  if v_kind = 'takeaway' then
    v_address := null;
  end if;

  -- الحجم: الطلب كله مش أكبر من 8 كيلوبايت، 40 سطر، 60 وحدة
  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'الطلب فاضي.');
  end if;

  if length(p_items::text) > 8000 then
    return jsonb_build_object('ok', false, 'error', 'الطلب كبير أوي.');
  end if;

  if jsonb_array_length(p_items) = 0 or jsonb_array_length(p_items) > 40 then
    return jsonb_build_object('ok', false, 'error', 'عدد الأصناف في الطلب مش مظبوط.');
  end if;

  -- الحدود: لكل عنوان، ولكل رقم، ولكل فرع
  if not public.rate_ok('ip:' || v_ip, 'menu_order_submit', 8, 600) then
    return jsonb_build_object('ok', false, 'error', 'بعتنالنا طلبات كتير من الجهاز ده. استنى شوية وجرّب تاني.');
  end if;

  if not public.rate_ok('ph:' || v_phone, 'menu_order_phone', 4, 3600) then
    return jsonb_build_object('ok', false, 'error', 'الرقم ده بعت طلبات كتير. استنى شوية أو كلّم المطعم.');
  end if;

  select * into v_branch from public.branches b where b.menu_slug = lower(trim(coalesce(p_slug, '')));
  if not found then
    return jsonb_build_object('ok', false, 'error', 'الرابط ده مش شغال.');
  end if;

  select * into v_menu from public.menus m where m.branch_id = v_branch.id;
  if not found or not v_menu.is_published then
    return jsonb_build_object('ok', false, 'error', 'المنيو مش متاح دلوقتي.');
  end if;

  if not public.rate_ok('br:' || v_branch.id::text, 'menu_order_branch', 40, 3600) then
    return jsonb_build_object('ok', false, 'error', 'الفرع مستلم طلبات كتير دلوقتي. جرّب بعد شوية.');
  end if;

  -- طلبين مستنيين بالكتير على نفس الرقم
  select count(*) into v_pending
  from public.menu_orders o
  where o.branch_id = v_branch.id
    and o.customer_phone = v_phone
    and o.status = 'pending'
    and o.expires_at > now();

  if v_pending >= 2 then
    return jsonb_build_object('ok', false, 'error', 'فيه طلب مستني الرد على الرقم ده. استنى الكاشير أو كلّم المطعم.');
  end if;

  for v_line in select * from jsonb_array_elements(p_items) loop
    select * into v_item
    from public.menu_items i
    where i.branch_id = v_branch.id
      and i.item_id = trim(coalesce(v_line ->> 'item_id', ''));

    if not found or not v_item.available then
      return jsonb_build_object('ok', false, 'error', 'صنف في الطلب مش متاح دلوقتي. حدّث المنيو وجرّب تاني.');
    end if;

    v_qty := coalesce((v_line ->> 'qty')::integer, 0);
    if v_qty < 1 or v_qty > 20 then
      return jsonb_build_object('ok', false, 'error', 'الكمية مش مظبوطة.');
    end if;

    v_units := v_units + v_qty;
    if v_units > 60 then
      return jsonb_build_object('ok', false, 'error', 'الطلب كبير أوي. اطلب على مرتين.');
    end if;

    v_price := v_item.price;
    v_vname := null;

    if nullif(trim(coalesce(v_line ->> 'variant_id', '')), '') is not null then
      select * into v_variant
      from public.menu_variants v
      where v.branch_id = v_branch.id
        and v.item_id = v_item.item_id
        and v.variant_id = trim(v_line ->> 'variant_id');

      if not found or not v_variant.available then
        return jsonb_build_object('ok', false, 'error', 'الحجم اللي اخترته مش متاح. حدّث المنيو وجرّب تاني.');
      end if;

      v_price := v_variant.price;
      v_vname := v_variant.name;
    end if;

    v_line_note := nullif(left(trim(coalesce(v_line ->> 'note', '')), 120), '');
    -- النسب بتاعة نوع الطلب اللي العميل اختاره: الدليفري والتيك أواي ليهم نسبهم
    -- اللي صاحب المطعم ظبطها في البرنامج. لو مش متظبطة، صفر ومفيش سطر في الصفحة.
    if v_kind = 'delivery' then
      v_srate := coalesce(v_item.delivery_service_rate, 0);
      v_trate := coalesce(v_item.delivery_tax_rate, 0);
    else
      v_srate := coalesce(v_item.takeaway_service_rate, 0);
      v_trate := coalesce(v_item.takeaway_tax_rate, 0);
    end if;

    v_subtotal := v_subtotal + (v_price * v_qty);
    v_service := v_service + round(v_price * v_qty * v_srate / 100, 2);
    v_tax := v_tax + round(v_price * v_qty * v_trate / 100, 2);
    v_lines := v_lines + 1;

    v_items := v_items || jsonb_build_array(jsonb_build_object(
      'item_id', v_item.item_id,
      'variant_id', v_variant.variant_id,
      'name', v_item.name,
      'variant_name', v_vname,
      'qty', v_qty,
      'price', v_price,
      'line_total', v_price * v_qty,
      'note', v_line_note,
      'service_rate', v_srate,
      'tax_rate', v_trate
    ));
  end loop;

  if v_lines = 0 then
    return jsonb_build_object('ok', false, 'error', 'الطلب فاضي.');
  end if;

  v_total := v_subtotal + v_service + v_tax;

  if p_expected_total is not null and abs(v_total - p_expected_total) > 0.01 then
    return jsonb_build_object(
      'ok', false,
      'price_changed', true,
      'total', v_total,
      'service_amount', v_service,
      'tax_amount', v_tax,
      'error', 'الأسعار اتغيّرت. راجع الطلب وجرّب تاني.'
    );
  end if;

  v_key := replace(gen_random_uuid()::text, '-', '')
           || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  v_ttl := greatest(60, coalesce(v_branch.menu_order_ttl_seconds, 600));

  insert into public.menu_orders (
    branch_id, client_key, kind, customer_name, customer_phone, customer_address,
    items, lines_count, units_count, subtotal, service_amount, tax_amount,
    total, currency, note, ip_hash, expires_at
  )
  values (
    v_branch.id, v_key, v_kind, v_name, v_phone, v_address,
    v_items, v_lines, v_units, v_subtotal, v_service, v_tax,
    v_total, v_menu.currency, v_note,
    encode(extensions.digest(coalesce(v_ip, 'unknown'), 'sha256'), 'hex'),
    now() + make_interval(secs => v_ttl)
  )
  returning id into v_order;

  select * into v_shop from public.shops s where s.id = v_branch.shop_id;

  return jsonb_build_object(
    'ok', true,
    'order_id', v_order,
    'client_key', v_key,
    'kind', v_kind,
    'total', v_total,
    'service_amount', v_service,
    'tax_amount', v_tax,
    'currency', v_menu.currency,
    'expires_at', now() + make_interval(secs => v_ttl),
    'shop_name', v_shop.name,
    'branch_name', v_branch.name,
    'contact_mobile', v_branch.contact_mobile,
    'contact_landline', v_branch.contact_landline,
    'response_minutes', greatest(1, coalesce(v_branch.menu_order_response_minutes, 5))
  );
end;
$function$;

commit;



-- ============================================================================
-- [22/36] egsoft-dashboard-order-detail.sql
-- تفاصيل الأوردر الملغي: طلب المالك وسؤال الجهاز وردّه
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
-- حارس: نسخة واحدة بس من public.request_order_detail بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','uuid','text','date'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'request_order_detail'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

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
-- حارس: نسخة واحدة بس من public.claim_order_detail_request بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'claim_order_detail_request'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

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
-- حارس: نسخة واحدة بس من public.answer_order_detail بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','uuid','boolean','jsonb','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'answer_order_detail'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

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
-- حارس: نسخة واحدة بس من public.order_detail_result بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','uuid'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'order_detail_result'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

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



-- ============================================================================
-- [23/36] egsoft-dashboard-menu-order-contacts-grant.sql
-- صلاحية push_branch_contacts للتطبيق (anon)
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — صلاحية رفع أرقام المطعم
-- ملف تكميلي صغير. بيتنفّذ بعد egsoft-dashboard-menu-orders.sql (20).
-- آمن لو اتنفّذ أكتر من مرة.
--
-- العيب اللي بيعالجه:
--   ملف 20 عمل push_branch_contacts واتقفلت على service_role بس، والتطبيق بيناديها
--   بالمفتاح المنشور (anon) زي باقي دوال الرفع. النتيجة على المشروع الشغال:
--   HTTP 401 «permission denied for function push_branch_contacts»، والتطبيق
--   بيوري للمالك «المشروع رفض المفتاح (401)» وهو بيحفظ أرقام المطعم.
--   ملف 20 اتصلّح، والملف ده بينفّذ نفس الصلاحية على المشاريع اللي عدّت 20
--   قبل التصليح، من غير ما تعيد تنفيذ الملف كله.
-- ============================================================================

begin;

revoke all on function public.push_branch_contacts(uuid, text, text, text, text) from public;
grant execute on function public.push_branch_contacts(uuid, text, text, text, text) to anon, authenticated, service_role;

commit;



-- ============================================================================
-- [24/36] egsoft-dashboard-branch-remove.sql
-- إزالة فرع من حساب المالك
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — إزالة فرع من حساب المالك
-- ملف تكميلي. بيتنفّذ بعد egsoft-dashboard-owner-signup.sql (وبعده
-- egsoft-dashboard-devices.sql اللي بيقفل الفروع اللي اتسلّمت لجهاز تاني).
-- آمن لو اتنفّذ أكتر من مرة.
--
-- الفكرة:
--   المالك بيعمل حساب على الموقع، وبيضيف فروعه بكود المطعم وكود الفرع. بعدين
--   بيلاقي فرع جوه حسابه جهازُه مش موجود خلاص (اتطبق مسح/إعادة تسطيب، أو كود
--   ضاع)، وعايز يشيله من حسابه من غير ما يبعت حد يعمل حاجة.
--
--   الفرع بيظهر على الحساب بتلات طرق (شوف dashboard_session_branch_ids):
--     1) الفرع تحت مطعم الحساب (owner_accounts.shop_id)
--     2) الفرع متسجل بنفس اسم المستخدم (branches.owner_username)
--     3) الفرع مربوط بالحساب بكود (owner_branch_links)
--   عشان كده «الإزالة» مش مسح لصف الفرع: المسح بيمسح مبيعات ومطبخ وشكاوى
--   وموظفين، وبيمنع صاحب الفرع من إنه يرجّعه بكوده. الإزالة هنا سطر في
--   owner_branch_hidden، ودوال الجلسة بتستبعده — فالفرع يختفي من الحساب في
--   كل الشاشات، والبيانات تفضل مكانها، ويرجع بكود المطعم وكود الفرع زي الأول.
--
--   الفرع الميت (اللي بطل يرفع) بيتشال من القاعدة كلها لوحده بعد 60 يوم
--   بـ purge_idle_branches، فالفرع المخفي مش بيفضل قاعد للأبد.
--
-- اللي بيضيفه:
--   1) جدول owner_branch_hidden
--   2) dashboard_session_branch_ids بقت بتستبعد الفروع المخفية
--   3) إضافة الفرع بكوده (أو إضافة مطعمه) بترجّعه تاني: بتمسح سطر الإخفاء
--   4) dashboard_remove_branch(token, branch_id): إزالة فرع من الحساب
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- 1) الفروع المخفية عن حساب المالك
--    مفيش مسح لأي بيانات فرع هنا: سطر واحد لكل (حساب، فرع).
-- ----------------------------------------------------------------------------
create table if not exists public.owner_branch_hidden (
  owner_account_id uuid not null references public.owner_accounts (id) on delete cascade,
  branch_id        uuid not null references public.branches (id) on delete cascade,
  hidden_at        timestamptz not null default now(),
  primary key (owner_account_id, branch_id)
);

comment on table public.owner_branch_hidden is
  'فرع شاله المالك من حسابه على الموقع. الفرع وبياناته بيفضلوا في القاعدة، وبيختفوا من الحساب بس، وبيرجعوا بكود المطعم/كود الفرع.';

alter table public.owner_branch_hidden enable row level security;
-- مفيش أي policy: الجدول بيتقرا ويتكتب من الدوال بس.
revoke all on public.owner_branch_hidden from anon, authenticated;

create index if not exists owner_branch_hidden_branch_idx
  on public.owner_branch_hidden (branch_id);

-- ----------------------------------------------------------------------------
-- 2) الفروع اللي الجلسة بتفتحها
--    نفس النسخة اللي في owner-signup، وبسطر واحد جديد: الفروع المخفية مش
--    داخلة. كل دوال الموقع بتمر من هنا (dashboard_branches وdashboard_days
--    وdashboard_ops...)، فالفرع المخفي بيختفي من كل الشاشات مرة واحدة.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_session_branch_ids بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_session_branch_ids'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_session_branch_ids(p_token text)
returns uuid[]
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.dashboard_sessions;
begin
  if coalesce(btrim(p_token), '') = '' then
    raise exception 'الجلسة مطلوبة، سجّل دخول تاني' using errcode = '28000';
  end if;

  select * into v_session
  from public.dashboard_sessions s
  where s.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
    and s.revoked_at is null
    and s.expires_at > now();

  if not found then
    raise exception 'الجلسة انتهت، سجّل دخول تاني' using errcode = '28000';
  end if;

  update public.dashboard_sessions set last_used_at = now() where id = v_session.id;

  if v_session.kind = 'branch' then
    return array[v_session.branch_id];
  end if;

  return (
    select coalesce(array_agg(b.id order by b.created_at), '{}'::uuid[])
    from public.branches b
    join public.owner_accounts a on a.id = v_session.owner_account_id
    where (b.shop_id = a.shop_id
       or lower(btrim(coalesce(b.owner_username, ''))) = a.username_key
       or exists (
         select 1 from public.owner_branch_links l
         where l.owner_account_id = a.id and l.branch_id = b.id
       ))
      and not exists (
        select 1 from public.owner_branch_hidden h
        where h.owner_account_id = a.id and h.branch_id = b.id
      )
  );
end;
$$;

revoke all on function public.dashboard_session_branch_ids(text) from public;

-- ----------------------------------------------------------------------------
-- 3) الرجوع: الفرع اللي بيتضاف بكوده بيرجع للحساب على طول
--    (أي إضافة لكود فرع بتكتب سطر في owner_branch_links)
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.owner_branch_link_unhide بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'owner_branch_link_unhide'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.owner_branch_link_unhide()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.owner_branch_hidden h
   where h.owner_account_id = new.owner_account_id
     and h.branch_id = new.branch_id;
  return new;
end;
$$;

revoke all on function public.owner_branch_link_unhide() from public;

drop trigger if exists owner_branch_links_unhide on public.owner_branch_links;
create trigger owner_branch_links_unhide
  after insert on public.owner_branch_links
  for each row execute function public.owner_branch_link_unhide();

-- ونفس الحاجة لو رجّع المطعم كله بكود المطعم: كل فروع المطعم بترجع، والمخفي
-- منها معاهم — لأن كود المطعم معناه «افتحلي كل حاجة تحت المطعم ده».
-- حارس: نسخة واحدة بس من public.owner_account_shop_unhide بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'owner_account_shop_unhide'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.owner_account_shop_unhide()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.shop_id is not null and new.shop_id is distinct from old.shop_id then
    delete from public.owner_branch_hidden h
     using public.branches b
     where h.branch_id = b.id
       and h.owner_account_id = new.id
       and b.shop_id = new.shop_id;
  end if;
  return new;
end;
$$;

revoke all on function public.owner_account_shop_unhide() from public;

drop trigger if exists owner_accounts_shop_unhide on public.owner_accounts;
create trigger owner_accounts_shop_unhide
  after update of shop_id on public.owner_accounts
  for each row execute function public.owner_account_shop_unhide();

-- ----------------------------------------------------------------------------
-- 4) إزالة فرع من حساب المالك
--    p_branch_id لازم يكون فرع ظاهر على الحساب دلوقتي، وإلا مفيش حاجة تتشال.
--    الرد بيقول هل الجهاز لسه بيرفع (آخر رفع أقل من ساعتين) عشان الشاشة
--    تكتب للمالك الحقيقة: جهاز شغال ولا جهاز مش موجود.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_remove_branch بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','uuid'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_remove_branch'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_remove_branch(
  p_token     text,
  p_branch_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.dashboard_sessions;
  v_account public.owner_accounts;
  v_branch  public.branches;
  v_live    boolean;
  v_left    integer;
begin
  if coalesce(btrim(p_token), '') = '' then
    raise exception 'الجلسة مطلوبة، سجّل دخول تاني' using errcode = '28000';
  end if;

  select * into v_session
  from public.dashboard_sessions s
  where s.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
    and s.revoked_at is null
    and s.expires_at > now();

  if not found then
    raise exception 'الجلسة انتهت، سجّل دخول تاني' using errcode = '28000';
  end if;

  if v_session.kind <> 'owner' then
    return jsonb_build_object('ok', false, 'error', 'الجلسة دي جلسة فرع. ادخل بحساب المالك.');
  end if;

  if p_branch_id is null then
    return jsonb_build_object('ok', false, 'error', 'اختار الفرع اللي عايز تشيله.');
  end if;

  select * into v_account from public.owner_accounts a where a.id = v_session.owner_account_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'الحساب مش موجود.');
  end if;

  select * into v_branch from public.branches b where b.id = p_branch_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'الفرع ده مش موجود خلاص، حدّث الصفحة.');
  end if;

  -- الفرع لازم يكون ظاهر على الحساب دلوقتي: مفيش حساب يشيل فرع مش بتاعه.
  if not (p_branch_id = any (public.dashboard_session_branch_ids(p_token))) then
    return jsonb_build_object('ok', false, 'error', 'الفرع ده مش على حسابك.');
  end if;

  v_live := v_branch.last_seen_at is not null
            and v_branch.last_seen_at > now() - interval '2 hours';

  insert into public.owner_branch_hidden (owner_account_id, branch_id)
  values (v_account.id, v_branch.id)
  on conflict (owner_account_id, branch_id) do update set hidden_at = now();

  -- الربط بكود الفرع بيتشال مع الإزالة، عشان الإضافة بكوده ترجّعه من غير ما
  -- يفضل سطر قديم معلّق.
  delete from public.owner_branch_links l
   where l.owner_account_id = v_account.id
     and l.branch_id = v_branch.id;

  select cardinality(public.dashboard_session_branch_ids(p_token)) into v_left;

  return jsonb_build_object(
    'ok', true,
    'branch_id', v_branch.id,
    'branch_name', v_branch.name,
    'branch_code', v_branch.code,
    'last_seen_at', v_branch.last_seen_at,
    'device_live', v_live,
    'branches', coalesce(v_left, 0)
  );
end;
$$;

revoke all on function public.dashboard_remove_branch(text, uuid) from public;
grant execute on function public.dashboard_remove_branch(text, uuid) to anon, authenticated;

commit;

-- ----------------------------------------------------------------------------
-- 5) تحقق سريع (بيطبع نتيجة، مش بيغيّر حاجة)
-- ----------------------------------------------------------------------------
do $$
declare
  v_table integer;
  v_funcs integer;
begin
  select count(*) into v_table
  from information_schema.tables
  where table_schema = 'public' and table_name = 'owner_branch_hidden';

  select count(*) into v_funcs
  from information_schema.routines
  where routine_schema = 'public'
    and routine_name in ('dashboard_remove_branch', 'owner_branch_link_unhide', 'owner_account_shop_unhide');

  raise notice 'جدول الفروع المخفية: % من 1', v_table;
  raise notice 'دوال الإزالة: % من 3', v_funcs;
end;
$$;



-- ============================================================================
-- [25/36] egsoft-dashboard-security-hardening.sql
-- تقفيل الثغرات: RLS، وقفل الدوال الداخلية، وحدود المحاولات
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — تقفيل الثغرات الأمنية
-- Supabase → SQL Editor → New query → الصق الملف كله → Run
--
-- الملف آمن لو اتنفّذ أكتر من مرة: كل أمر فيه if exists / create or replace.
-- بيتنفّذ بعد egsoft-dashboard-branch-remove.sql (آخر ملف في الترتيب).
--
-- اللي بيقفله:
--   1) app_settings و device_audit كانوا من غير RLS: أي حد بمفتاح الموقع
--      كان يقدر يقرا ويكتب فيهم (public_site_url، enforce_subscription، سجل الأجهزة).
--   2) دوال داخلية كانت مفتوحة لأي حد بينادي REST (PUBLIC + anon): أسرار
--      الاشتراك، عدّاد المحاولات، أدوات الصيانة. اتقفلت وبقت على service_role وبس.
--   3) request_ip كانت بتاخد أول عنوان في x-forwarded-for — عنوان العميل نفسه
--      بيبعته، فحد يقدر يلف على حدود المحاولات والشكاوى. بقت على cf-connecting-ip.
--   4) صفحة الشكوى العامة كان عندها حد لكل فرع بس، مفيش حد لكل عنوان.
--   5) كلمات السر كانت bcrypt بكلفة 6 (الافتراضي في pgcrypto). بقت 10.
--   6) رسالة الدخول وطلب استعادة كلمة السر كانوا بيفرّقوا بين حساب موجود
--      وحساب مش موجود (تعداد حسابات). بقوا رد واحد.
--
-- مفيش أي بيانات بتتغير هنا. كل اللي بيتغير صلاحيات ودوال.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1) الجدولين اللي كانوا من غير RLS
-- ----------------------------------------------------------------------------
alter table public.app_settings enable row level security;
alter table public.device_audit  enable row level security;

revoke all on table public.app_settings from anon, authenticated;
revoke all on table public.device_audit  from anon, authenticated;

-- ----------------------------------------------------------------------------
-- 2) الدوال: نفس النسخ الشغالة، بفرق واحد في كل واحدة
-- ----------------------------------------------------------------------------

-- حارس: نسخة واحدة بس من public.request_ip بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'request_ip'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.request_ip()
 RETURNS text
 LANGUAGE plpgsql
 STABLE
AS $function$
declare
  h jsonb;
  v text;
begin
  begin
    h := coalesce(current_setting('request.headers', true), '{}')::jsonb;
  exception when others then
    return 'unknown';
  end;

  -- cf-connecting-ip بتحطها Cloudflare على الحدود، والعميل ما يقدرش يزوّرها.
  -- بعدها x-real-ip، وبعدها آخر عنوان في x-forwarded-for — ده العنوان اللي
  -- السيرفر نفسه ضافه، مش اللي العميل كتبه في أول الهيدر.
  v := nullif(btrim(coalesce(h->>'cf-connecting-ip', '')), '');
  if v is null then
    v := nullif(btrim(coalesce(h->>'x-real-ip', '')), '');
  end if;
  if v is null then
    select nullif(btrim(t.x), '') into v
    from unnest(string_to_array(coalesce(h->>'x-forwarded-for', ''), ',')) with ordinality as t(x, i)
    order by t.i desc
    limit 1;
  end if;
  return coalesce(v, 'unknown');
end;
$function$;

-- حارس: نسخة واحدة بس من public.dashboard_request_ip بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_request_ip'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.dashboard_request_ip()
 RETURNS text
 LANGUAGE plpgsql
 STABLE
AS $function$
declare
  h jsonb;
  v text;
begin
  begin
    h := coalesce(current_setting('request.headers', true), '{}')::jsonb;
  exception when others then
    return 'unknown';
  end;
  v := nullif(btrim(coalesce(h->>'cf-connecting-ip', '')), '');
  if v is null then
    v := nullif(btrim(coalesce(h->>'x-real-ip', '')), '');
  end if;
  if v is null then
    select nullif(btrim(t.x), '') into v
    from unnest(string_to_array(coalesce(h->>'x-forwarded-for', ''), ',')) with ordinality as t(x, i)
    order by t.i desc
    limit 1;
  end if;
  return coalesce(v, 'unknown');
end;
$function$;

-- حارس: نسخة واحدة بس من public.submit_complaint بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','integer','text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'submit_complaint'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.submit_complaint(p_token text, p_rating integer DEFAULT NULL::integer, p_reason text DEFAULT NULL::text, p_body text DEFAULT NULL::text, p_phone text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch   public.branches;
  v_rating   smallint;
  v_reason   text := nullif(trim(coalesce(p_reason, '')), '');
  v_body     text := nullif(trim(coalesce(p_body, '')), '');
  v_phone    text := nullif(trim(coalesce(p_phone, '')), '');
  v_recent   integer;
  v_duplicate uuid;
  v_new      public.complaints;
begin
  select * into v_branch
  from public.branches b
  where b.complaint_token = nullif(trim(p_token), '');

  if not found then
    return jsonb_build_object('ok', false, 'error', 'الرابط مش مظبوط.');
  end if;

  if p_rating is null then
    v_rating := null;
  elsif p_rating between 1 and 5 then
    v_rating := p_rating::smallint;
  else
    return jsonb_build_object('ok', false, 'error', 'التقييم لازم من 1 لـ 5.');
  end if;

  if v_reason is not null and v_reason not in ('food', 'service', 'wait', 'clean', 'price', 'other') then
    return jsonb_build_object('ok', false, 'error', 'السبب مش معروف.');
  end if;

  if v_body is not null and char_length(v_body) > 1000 then
    v_body := left(v_body, 1000);
  end if;

  if v_phone is not null and char_length(v_phone) > 20 then
    v_phone := left(v_phone, 20);
  end if;

  if v_rating is null and v_reason is null and v_body is null then
    return jsonb_build_object('ok', false, 'error', 'اكتب لنا حاجة صغيرة الأول.');
  end if;

  select count(*) into v_recent
  from public.complaints c
  where c.branch_id = v_branch.id
    and c.created_at > now() - interval '10 minutes';

  if v_recent >= 10 then
    return jsonb_build_object('ok', false, 'error', 'وصلتنا شكاوى كتير دلوقتي. جرّب بعد شوية.');
  end if;

  select c.id into v_duplicate
  from public.complaints c
  where c.branch_id = v_branch.id
    and coalesce(c.rating, 0) = coalesce(v_rating, 0)
    and coalesce(c.reason, '') = coalesce(v_reason, '')
    and coalesce(c.body, '') = coalesce(v_body, '')
    and coalesce(c.phone, '') = coalesce(v_phone, '')
    and c.created_at > now() - interval '2 minutes'
  order by c.created_at desc
  limit 1;

  if found then
    return jsonb_build_object('ok', true, 'duplicate', true, 'id', v_duplicate);
  end if;

  -- حد لكل عنوان على مستوى كل الفروع، مش لكل فرع بس: صفحة الشكوى عامة ومفتوحة.
  if not public.rate_ok(public.request_ip(), 'complaint', 30, 600) then
    return jsonb_build_object('ok', false, 'error', 'وصلتنا شكاوى كتير من الجهاز ده دلوقتي. جرّب بعد شوية.');
  end if;

  insert into public.complaints (shop_id, branch_id, rating, reason, body, phone)
  values (v_branch.shop_id, v_branch.id, v_rating, v_reason, v_body, v_phone)
  returning * into v_new;

  return jsonb_build_object('ok', true, 'duplicate', false, 'id', v_new.id, 'created_at', v_new.created_at);
end;
$function$;

-- حارس: نسخة واحدة بس من public.set_branch_password بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'set_branch_password'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.set_branch_password(p_branch_id uuid, p_ingest_key text, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch public.branches;
begin
  if length(coalesce(p_password, '')) < 8 then
    raise exception 'كلمة السر لازم 8 حروف أو أكتر' using errcode = '22023';
  end if;

  select * into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  update public.branches
     set login_password_hash = extensions.crypt(p_password, extensions.gen_salt('bf', 10)),
         login_password_updated_at = now(),
         login_failed_count = 0,
         login_locked_until = null
   where id = v_branch.id;

  -- تغيير كلمة السر بيقفل أي جلسة مفتوحة للفرع
  update public.branch_sessions
     set revoked_at = now()
   where branch_id = v_branch.id
     and revoked_at is null;

  return jsonb_build_object(
    'ok', true,
    'branch_id', v_branch.id,
    'branch_code', v_branch.code,
    'updated_at', now()
  );
end;
$function$;

-- حارس: نسخة واحدة بس من public.dashboard_change_password بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_change_password'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.dashboard_change_password(p_token text, p_current text, p_new text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_session public.dashboard_sessions;
  v_account public.owner_accounts;
begin
  if coalesce(btrim(p_token), '') = '' then
    raise exception 'الجلسة مطلوبة، سجّل دخول تاني' using errcode = '28000';
  end if;

  select * into v_session
  from public.dashboard_sessions s
  where s.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
    and s.revoked_at is null
    and s.expires_at > now();

  if not found then
    raise exception 'الجلسة انتهت، سجّل دخول تاني' using errcode = '28000';
  end if;

  if v_session.kind <> 'owner' then
    return jsonb_build_object('ok', false, 'error', 'الجلسة دي جلسة فرع. ادخل بحساب المالك.');
  end if;

  if length(coalesce(p_new, '')) < 8 then
    return jsonb_build_object('ok', false, 'error', 'كلمة السر الجديدة لازم 8 حروف على الأقل');
  end if;

  if p_new = p_current then
    return jsonb_build_object('ok', false, 'error', 'كلمة السر الجديدة زي القديمة. اكتب واحدة تانية.');
  end if;

  select * into v_account from public.owner_accounts a where a.id = v_session.owner_account_id;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'الحساب مش موجود');
  end if;

  if v_account.password_hash is null then
    return jsonb_build_object('ok', false, 'error', 'الحساب ده لسه ما اتظبطتلوش كلمة سر.');
  end if;

  if not public.dashboard_password_ok(p_current, v_account.password_hash) then
    perform public.dashboard_note_failure('owner', v_account.username_key);
    return jsonb_build_object('ok', false, 'error', 'كلمة السر الحالية غلط');
  end if;

  perform public.dashboard_clear_failures('owner', v_account.username_key);

  update public.owner_accounts
     set password_hash = extensions.crypt(p_new, extensions.gen_salt('bf', 10)),
         failed_count = 0,
         locked_until = null,
         updated_at = now()
   where id = v_account.id;

  if v_account.user_id is not null then
    update auth.users
       set encrypted_password = extensions.crypt(p_new, extensions.gen_salt('bf', 10)),
           updated_at = now()
     where id = v_account.user_id;
  end if;

  -- باقي الأجهزة بتخرج، والجهاز ده بيفضل داخل
  update public.dashboard_sessions
     set revoked_at = now()
   where owner_account_id = v_account.id
     and revoked_at is null
     and id <> v_session.id;

  return jsonb_build_object('ok', true, 'changed_at', now());
end;
$function$;

-- حارس: نسخة واحدة بس من public.dashboard_login_owner بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_login_owner'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.dashboard_login_owner(p_username text, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_account  public.owner_accounts;
  v_token    text;
  v_expires  timestamptz := now() + interval '12 hours';
  v_generic  text := 'اسم المستخدم أو كلمة السر غلط';
  v_branches integer;
  v_ip_until timestamptz;
  v_key      text;
  v_email    text;
  v_shop     public.shops;
begin
  if coalesce(btrim(p_username), '') = '' or coalesce(p_password, '') = '' then
    raise exception 'اسم المستخدم وكلمة السر مطلوبين' using errcode = '22023';
  end if;

  v_key := lower(btrim(p_username));

  -- محاولات كتير من نفس العنوان: بنرفض قبل أي فحص تاني.
  v_ip_until := public.dashboard_ip_blocked_until('owner', v_key);
  if v_ip_until is not null then
    return jsonb_build_object(
      'ok', false,
      'error', 'محاولات كتير غلط من الجهاز ده. جرّب تاني بعد شوية.',
      'retry_after', v_ip_until
    );
  end if;

  -- 1) اسم المستخدم
  select * into v_account
  from public.owner_accounts a
  where a.username_key = v_key;

  -- 2) كود المطعم
  if not found then
    select a.* into v_account
    from public.shops s
    join public.owner_accounts a on a.user_id = s.owner_id
    where upper(btrim(s.code)) = upper(btrim(p_username))
    limit 1;
  end if;

  -- 3) الإيميل
  if not found then
    select a.* into v_account
    from public.owner_accounts a
    join auth.users u on u.id = a.user_id
    where lower(btrim(u.email)) = v_key
    limit 1;
  end if;

  if not found then
    perform public.dashboard_note_failure('owner', v_key);
    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  -- نفس الرسالة العامة: الرد ما بيفرقش بين حساب موجود وحساب مش موجود.
  if v_account.password_hash is null then
    perform public.dashboard_note_failure('owner', v_key);
    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  -- قفل الحساب آخر حل: بيتفعّل بس بعد محاولات كتير من عناوين مختلفة،
  -- وعددها أكبر بكتير من أي حد بيكتب باسوره غلط.
  if v_account.locked_until is not null and v_account.locked_until > now() then
    return jsonb_build_object(
      'ok', false,
      'error', 'محاولات كتير غلط على الحساب ده. جرّب تاني بعد شوية.',
      'locked_until', v_account.locked_until
    );
  end if;

  if not public.dashboard_password_ok(p_password, v_account.password_hash) then
    perform public.dashboard_note_failure('owner', v_key);
    update public.owner_accounts
       set failed_count = case when failed_count + 1 >= 100 then 0 else failed_count + 1 end,
           locked_until = case when failed_count + 1 >= 100 then now() + interval '30 minutes' else locked_until end
     where id = v_account.id;
    return jsonb_build_object('ok', false, 'error', v_generic);
  end if;

  perform public.dashboard_clear_failures('owner', v_key);

  update public.owner_accounts
     set failed_count = 0,
         locked_until = null,
         last_login_at = now()
   where id = v_account.id;

  v_token := public.dashboard_new_token();

  insert into public.dashboard_sessions (kind, owner_account_id, token_hash, expires_at)
  values ('owner', v_account.id, encode(extensions.digest(v_token, 'sha256'), 'hex'), v_expires);

  delete from public.dashboard_sessions
  where owner_account_id = v_account.id
    and expires_at < now() - interval '7 days';

  select count(*) into v_branches
  from public.branches b
  where b.shop_id = v_account.shop_id
     or lower(btrim(coalesce(b.owner_username, ''))) = v_account.username_key
     or exists (
       select 1 from public.owner_branch_links l
       where l.owner_account_id = v_account.id and l.branch_id = b.id
     );

  select u.email into v_email from auth.users u where u.id = v_account.user_id;

  select * into v_shop from public.shops s where s.id = v_account.shop_id;

  return jsonb_build_object(
    'ok', true,
    'kind', 'owner',
    'token', v_token,
    'expires_at', v_expires,
    'username', v_account.username,
    'email', v_email,
    'shop_name', v_shop.name,
    'shop_code', v_shop.code,
    'branches', v_branches
  );
end;
$function$;

-- حارس: نسخة واحدة بس من public.owner_reset_request بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'owner_reset_request'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.owner_reset_request(p_identifier text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_account public.owner_accounts;
  v_shop_id uuid;
  v_branch  public.branches;
  v_pending public.owner_password_resets;
  v_ip      text := coalesce(public.request_ip(), '0.0.0.0');
begin
  if coalesce(btrim(p_identifier), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'اكتب إيميلك أو اسم المستخدم');
  end if;

  if not public.rate_ok(v_ip, 'owner_reset', 5, 3600) then
    return jsonb_build_object('ok', false, 'error', 'طلبات كتير من الجهاز ده. جرّب تاني بعد شوية.');
  end if;

  v_account := public.resolve_owner_account(p_identifier);

  -- رد واحد للحالتين: حساب مش موجود، أو حساب من غير جهاز معتمد.
  if v_account.id is null then
    return jsonb_build_object(
      'ok', false,
      'no_device', true,
      'error', 'مفيش جهاز رئيسي معتمد يغيّر منه كلمة السر. راجع الإيميل أو اسم المستخدم، واعتمد الجهاز الرئيسي من تطبيق الكاشير.'
    );
  end if;

  v_shop_id := v_account.shop_id;

  if v_shop_id is null then
    select b.shop_id into v_shop_id
    from public.owner_branch_links l
    join public.branches b on b.id = l.branch_id
    where l.owner_account_id = v_account.id
    order by l.created_at
    limit 1;
  end if;

  if v_shop_id is null then
    return jsonb_build_object(
      'ok', false,
      'error', 'الحساب ده لسه مش مربوط بمطعم، فمفيش جهاز يستقبل الطلب. اربط المطعم الأول أو غيّر كلمة السر من إعدادات جهاز الفرع.'
    );
  end if;

  v_branch := public.shop_main_branch(v_shop_id);

  if v_branch.id is null or v_branch.approved_machine_id is null then
    return jsonb_build_object(
      'ok', false,
      'no_device', true,
      'error', 'مفيش جهاز رئيسي معتمد يغيّر منه كلمة السر. راجع الإيميل أو اسم المستخدم، واعتمد الجهاز الرئيسي من تطبيق الكاشير.'
    );
  end if;

  select * into v_pending
  from public.owner_password_resets r
  where r.owner_account_id = v_account.id
    and r.state = 'pending'
    and r.expires_at > now()
  order by r.created_at desc
  limit 1;

  if found then
    return jsonb_build_object(
      'ok', true,
      'existing', true,
      'request_id', v_pending.id,
      'branch_name', v_branch.name,
      'device_label', v_branch.approved_machine_label,
      'expires_at', v_pending.expires_at
    );
  end if;

  insert into public.owner_password_resets (owner_account_id, shop_id, branch_id, asked_text, asked_ip)
  values (v_account.id, v_shop_id, v_branch.id, btrim(p_identifier), v_ip)
  returning * into v_pending;

  return jsonb_build_object(
    'ok', true,
    'existing', false,
    'request_id', v_pending.id,
    'branch_name', v_branch.name,
    'device_label', v_branch.approved_machine_label,
    'expires_at', v_pending.expires_at
  );
end;
$function$;

-- ----------------------------------------------------------------------------
-- 3) الصلاحيات: مفيش EXECUTE لـ PUBLIC، والدوال الداخلية مقفولة
--    (دوال الأدمن بتفضل مفتوحة لـ authenticated لأن شاشة الأدمن بتشتغل بجلسة
--    إيميل؛ اللي بيتقفل هو anon اللي مش مسجل دخول أصلاً.)
-- ----------------------------------------------------------------------------
revoke execute on all functions in schema public from public;

alter default privileges in schema public revoke execute on functions from public;

grant execute on function public.admin_set_shop_install_required(p_shop_code text, p_on boolean) to anon, authenticated;
grant execute on function public.answer_order_detail(p_branch_id uuid, p_ingest_key text, p_request_id uuid, p_found boolean, p_detail jsonb, p_note text, p_machine_id text) to anon, authenticated;
grant execute on function public.branch_complaint_link(p_branch_id uuid, p_ingest_key text) to anon, authenticated;
grant execute on function public.branch_complaint_read(p_branch_id uuid, p_ingest_key text, p_complaint_id uuid) to anon, authenticated;
grant execute on function public.branch_complaints(p_branch_id uuid, p_ingest_key text, p_limit integer) to anon, authenticated;
grant execute on function public.branch_login(p_code text, p_password text) to anon, authenticated;
grant execute on function public.branch_logout(p_token text) to anon, authenticated;
grant execute on function public.branch_password_resets(p_branch_id uuid, p_ingest_key text) to anon, authenticated;
grant execute on function public.branch_session_data(p_token text, p_date date) to anon, authenticated;
grant execute on function public.branch_subscription_ok(p_branch_id uuid) to anon, authenticated;
grant execute on function public.claim_next_menu_order(p_branch_id uuid, p_ingest_key text, p_device_id text, p_machine_id text) to anon, authenticated;
grant execute on function public.claim_next_table_order(p_branch_id uuid, p_ingest_key text, p_device_id text, p_machine_id text) to anon, authenticated;
grant execute on function public.claim_order_detail_request(p_branch_id uuid, p_ingest_key text, p_machine_id text) to anon, authenticated;
grant execute on function public.claim_sync_request(p_branch_id uuid, p_ingest_key text, p_machine_id text) to anon, authenticated;
grant execute on function public.create_branch_for_owner(p_name text, p_currency text, p_timezone text) to anon, authenticated;
grant execute on function public.create_dining_table(p_branch_id uuid, p_label text) to anon, authenticated;
grant execute on function public.dashboard_branches(p_token text) to anon, authenticated;
grant execute on function public.dashboard_change_password(p_token text, p_current text, p_new text) to anon, authenticated;
grant execute on function public.dashboard_day(p_token text, p_branch_ids uuid[], p_date date) to anon, authenticated;
grant execute on function public.dashboard_days(p_token text, p_branch_ids uuid[], p_since date) to anon, authenticated;
grant execute on function public.dashboard_link_branch(p_token text, p_shop_code text, p_branch_code text) to anon, authenticated;
grant execute on function public.dashboard_link_restaurant(p_token text, p_code text) to anon, authenticated;
grant execute on function public.dashboard_login_branch(p_code text, p_password text) to anon, authenticated;
grant execute on function public.dashboard_login_owner(p_username text, p_password text) to anon, authenticated;
grant execute on function public.dashboard_logout(p_token text) to anon, authenticated;
grant execute on function public.dashboard_ops(p_token text, p_branch_ids uuid[], p_work_date date) to anon, authenticated;
grant execute on function public.dashboard_remove_branch(p_token text, p_branch_id uuid) to anon, authenticated;
grant execute on function public.dashboard_request_ip() to anon, authenticated;
grant execute on function public.dashboard_request_sync(p_token text, p_branch_ids uuid[]) to anon, authenticated;
grant execute on function public.dashboard_restaurant(p_token text) to anon, authenticated;
grant execute on function public.dashboard_session_info(p_token text) to anon, authenticated;
grant execute on function public.dashboard_trend(p_token text, p_branch_ids uuid[], p_start date, p_end date) to anon, authenticated;
grant execute on function public.decide_device_request(p_request_id uuid, p_decision text, p_reason text) to anon, authenticated;
grant execute on function public.decide_menu_order(p_branch_id uuid, p_ingest_key text, p_order_id uuid, p_accept boolean, p_app_order_no text, p_ready_minutes integer, p_refuse_code text, p_refuse_reason text, p_machine_id text) to anon, authenticated;
grant execute on function public.decide_table_order(p_branch_id uuid, p_ingest_key text, p_order_id uuid, p_accept boolean, p_app_order_no text, p_refuse_code text, p_refuse_reason text, p_machine_id text, p_table_open boolean) to anon, authenticated;
grant execute on function public.ingest_attendance(p_branch_id uuid, p_ingest_key text, p_work_date date, p_staff jsonb, p_attendance jsonb, p_machine_id text) to anon, authenticated;
grant execute on function public.ingest_hourly_summary(p_branch_id uuid, p_ingest_key text, p_bucket_hour timestamp with time zone, p_payload jsonb, p_machine_id text) to anon, authenticated;
grant execute on function public.is_platform_admin() to anon, authenticated;
grant execute on function public.list_branch_devices() to anon, authenticated;
grant execute on function public.list_branch_install_codes() to anon, authenticated;
grant execute on function public.list_branch_menus() to anon, authenticated;
grant execute on function public.list_device_requests(p_limit integer) to anon, authenticated;
grant execute on function public.list_dining_tables() to anon, authenticated;
grant execute on function public.menu_order_status(p_order_id uuid, p_client_key text) to anon, authenticated;
grant execute on function public.order_detail_result(p_token text, p_request_id uuid) to anon, authenticated;
grant execute on function public.owner_complaint_read(p_complaint_id uuid) to anon, authenticated;
grant execute on function public.owner_complaints(p_limit integer) to anon, authenticated;
grant execute on function public.owner_reset_request(p_identifier text) to anon, authenticated;
grant execute on function public.owner_reset_state(p_request_id uuid) to anon, authenticated;
grant execute on function public.public_complaint_shop(p_token text) to anon, authenticated;
grant execute on function public.public_menu(p_slug text) to anon, authenticated;
grant execute on function public.public_menu_order(p_slug text) to anon, authenticated;
grant execute on function public.public_menu_revision(p_slug text) to anon, authenticated;
grant execute on function public.public_site_base() to anon, authenticated;
grant execute on function public.public_table(p_token text) to anon, authenticated;
grant execute on function public.purge_table_orders() to anon, authenticated;
grant execute on function public.push_branch_contacts(p_branch_id uuid, p_ingest_key text, p_mobile text, p_landline text, p_machine_id text) to anon, authenticated;
grant execute on function public.push_menu(p_branch_id uuid, p_ingest_key text, p_menu jsonb, p_machine_id text) to anon, authenticated;
grant execute on function public.regenerate_menu_slug(p_branch_id uuid) to anon, authenticated;
grant execute on function public.regenerate_table_token(p_table_id uuid) to anon, authenticated;
grant execute on function public.register_branch(p_shop_code text, p_branch_name text, p_branch_code text, p_currency text, p_timezone text, p_install_code text, p_owner_username text, p_owner_new_account boolean) to anon, authenticated;
grant execute on function public.register_new_restaurant(p_restaurant_name text, p_branch_name text, p_branch_code text, p_currency text, p_timezone text, p_device_ref text) to anon, authenticated;
grant execute on function public.reissue_install_code(p_branch_id uuid) to anon, authenticated;
grant execute on function public.release_menu_order(p_branch_id uuid, p_ingest_key text, p_order_id uuid, p_machine_id text) to anon, authenticated;
grant execute on function public.release_table_order(p_branch_id uuid, p_ingest_key text, p_order_id uuid, p_machine_id text) to anon, authenticated;
grant execute on function public.request_device_move(p_branch_id uuid, p_ingest_key text, p_machine_id text, p_machine_label text) to anon, authenticated;
grant execute on function public.request_order_detail(p_token text, p_branch_id uuid, p_invoice_ref text, p_business_date date) to anon, authenticated;
grant execute on function public.rollup_old_hours(p_keep_days integer, p_dry_run boolean) to anon, authenticated;
grant execute on function public.run_retention_cleanup() to anon, authenticated;
grant execute on function public.run_storage_cleanup() to anon, authenticated;
grant execute on function public.set_branch_password(p_branch_id uuid, p_ingest_key text, p_password text) to anon, authenticated;
grant execute on function public.set_dining_table_active(p_table_id uuid, p_active boolean) to anon, authenticated;
grant execute on function public.submit_complaint(p_token text, p_rating integer, p_reason text, p_body text, p_phone text) to anon, authenticated;
grant execute on function public.submit_menu_order(p_slug text, p_items jsonb, p_kind text, p_name text, p_phone text, p_address text, p_note text, p_expected_total numeric) to anon, authenticated;
grant execute on function public.submit_table_order(p_token text, p_items jsonb, p_note text, p_expected_total numeric) to anon, authenticated;
grant execute on function public.sync_dining_tables(p_branch_id uuid, p_ingest_key text, p_machine_id text, p_labels text[]) to anon, authenticated;
grant execute on function public.sync_owner_password_from_main_branch() to anon, authenticated;
grant execute on function public.table_order_status(p_order_id uuid, p_client_key text) to anon, authenticated;
grant execute on function public.add_branch(p_shop_id uuid, p_branch_name text, p_branch_code text, p_currency text, p_timezone text) to authenticated;
grant execute on function public.attach_branch(p_code text, p_password text) to authenticated;
grant execute on function public.claim_shop_by_code(p_code text) to authenticated;
grant execute on function public.create_shop_code(p_shop_name text) to authenticated;
grant execute on function public.create_shop_with_branch(p_shop_name text, p_branch_name text, p_branch_code text, p_currency text, p_timezone text) to authenticated;
grant execute on function public.current_owner_branch_ids() to authenticated;
grant execute on function public.current_owner_shop_ids() to authenticated;
grant execute on function public.owner_link_branch(p_shop_code text, p_branch_code text) to authenticated;
grant execute on function public.owner_link_restaurant(p_code text) to authenticated;
grant execute on function public.owner_register(p_full_name text, p_mobile text, p_username text, p_password text) to authenticated;
grant execute on function public.owner_sync_password() to authenticated;
grant execute on function public.request_branch_sync(p_branch_id uuid) to authenticated;

revoke execute on function public.branch_login_allowed(p_ip text) from anon, authenticated, public;
revoke execute on function public.branch_login_note(p_ip text, p_branch_code text) from anon, authenticated, public;
revoke execute on function public.dashboard_clear_failures(p_kind text, p_account_key text) from anon, authenticated, public;
revoke execute on function public.dashboard_ip_blocked_until(p_kind text, p_account_key text) from anon, authenticated, public;
revoke execute on function public.dashboard_ip_key() from anon, authenticated, public;
revoke execute on function public.dashboard_new_token() from anon, authenticated, public;
revoke execute on function public.dashboard_note_failure(p_kind text, p_account_key text) from anon, authenticated, public;
revoke execute on function public.dashboard_password_ok(p_password text, p_hash text) from anon, authenticated, public;
revoke execute on function public.dashboard_scoped_branch_ids(p_token text, p_branch_ids uuid[]) from anon, authenticated, public;
revoke execute on function public.dashboard_session_branch_ids(p_token text) from anon, authenticated, public;
revoke execute on function public.device_state(p_branch_id uuid, p_machine_id text) from anon, authenticated, public;
revoke execute on function public.enforce_branch_subscription() from anon, authenticated, public;
revoke execute on function public.get_subscription_secret() from anon, public;
revoke execute on function public.issue_subscription_code(p_branch_code text, p_month date) from anon, public;
revoke execute on function public.list_subscription_codes(p_limit integer) from anon, public;
revoke execute on function public.maintenance_is_protected(p_table text) from anon, authenticated, public;
revoke execute on function public.maintenance_live_bytes() from anon, authenticated, public;
revoke execute on function public.maintenance_report() from anon, authenticated, public;
revoke execute on function public.maintenance_table_live_bytes(p_schema text, p_table text, p_rows_baseline bigint) from anon, authenticated, public;
revoke execute on function public.maintenance_time_column(p_table text) from anon, authenticated, public;
revoke execute on function public.new_install_code() from anon, authenticated, public;
revoke execute on function public.owner_account_shop_unhide() from anon, authenticated, public;
revoke execute on function public.owner_branch_link_unhide() from anon, authenticated, public;
revoke execute on function public.sync_owner_account_from_branch() from anon, authenticated, public;

-- ============================================================================
-- الجزء التاني — تقفيل إضافي بالمجان (خطة Supabase المجانية)
-- نفس الملف آمن لو اتشغّل أكتر من مرة. مفيش أي بيانات بتتغير.
--
--   7) جدول الشكاوى: صلاحية القراءة كانت مفتوحة لدور anon على المشروع الحقيقي
--      (اتأكدنا منها: طلب REST على /complaints بمفتاح الموقع بيرجّع 200 بدل 401).
--      اتقفلت. الشكاوى بتتقرا من owner_complaints بس.
--   8) محاولات الدخول: كان الحد مربوط بالحساب + الجهاز، فحد يقدر يجرّب أسماء
--      مستخدمين كتير من نفس الجهاز من غير ما يتوقف. بقى فيه حد للجهاز نفسه:
--      6 محاولات فاشلة في الدقيقة، أو 20 في الساعة، أو 60 محاولة في الساعة.
--   9) كلمة السر الطويلة أوي: bcrypt بيشتغل على طول المدخل، فكلمة سر بميجا
--      كانت بتكلّف السيرفر دقايق. بقى فيه سقف 200 حرف قبل أي حساب.
--  10) صفحة الشكوى: الحد لكل جهاز اتشد لـ 10 في 10 دقايق + 20 في الساعة،
--      والحد لكل فرع فضل 10 في 10 دقايق زي ما كان، عشان المطعم المشغول ما يتقفلش.
--  11) الجلسات: أقصى 10 جلسات مفتوحة للحساب الواحد (أو للفرع)، والأقدم بيتقفل.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 7) الشكاوى: مفيش قراءة مباشرة من anon
-- ----------------------------------------------------------------------------
revoke all on table public.complaints from anon;

-- دالة الـ trigger بتاعة مزامنة كلمة السر مش محتاجة تكون قابلة للنداء من بره
revoke execute on function public.sync_owner_password_from_main_branch() from anon, authenticated, public;

-- ----------------------------------------------------------------------------
-- 8) حد المحاولات لكل جهاز على مستوى كل الحسابات
--    نفس الدالة اللي بتتنادى في أول تسجيل الدخول، بقت بترجّع حجب كمان لو
--    الجهاز نفسه زوّد المحاولات الفاشلة على أي حساب.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_ip_blocked_until بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_ip_blocked_until'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.dashboard_ip_blocked_until(p_kind text, p_account_key text)
 RETURNS timestamp with time zone
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_ip     text := public.dashboard_ip_key();
  v_key    text := left(coalesce(p_account_key, ''), 120);
  v_until  timestamptz;
  v_minute bigint;
  v_hour   bigint;
  v_total  bigint;
begin
  select a.blocked_until into v_until
  from public.dashboard_login_attempts a
  where a.kind = p_kind
    and a.account_key = v_key
    and a.ip_key = v_ip
    and a.blocked_until is not null
    and a.blocked_until > now()
  limit 1;

  -- الحد الجديد: الجهاز الواحد على كل الحسابات، مش الحساب الواحد بس
  select count(*) filter (where a.last_failed_at > now() - interval '1 minute'),
         count(*) filter (where a.last_failed_at > now() - interval '1 hour'),
         coalesce(sum(a.failed_count) filter (where a.last_failed_at > now() - interval '1 hour'), 0)
    into v_minute, v_hour, v_total
  from public.dashboard_login_attempts a
  where a.kind = p_kind
    and a.ip_key = v_ip;

  if v_minute >= 6 then
    return greatest(coalesce(v_until, now()), now() + interval '5 minutes');
  end if;

  if v_hour >= 20 or v_total >= 60 then
    return greatest(coalesce(v_until, now()), now() + interval '30 minutes');
  end if;

  return v_until;
end;
$function$;

-- ----------------------------------------------------------------------------
-- 9) سقف طول كلمة السر قبل حساب الهاش
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_password_ok بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_password_ok'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.dashboard_password_ok(p_password text, p_hash text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if p_hash is null or char_length(p_hash) < 20 or char_length(p_hash) > 200 then
    return false;
  end if;

  -- bcrypt بيكلّف على طول المدخل: مدخل أطول من 200 حرف بيترفض قبل أي حساب
  if char_length(coalesce(p_password, '')) > 200 then
    return false;
  end if;

  return extensions.digest(extensions.crypt(coalesce(p_password, ''), p_hash), 'sha256')
       = extensions.digest(p_hash, 'sha256');
end;
$function$;

-- نفس السقف على اسم المستخدم/كود الفرع اللي بيتسجل في جدول المحاولات
-- حارس: نسخة واحدة بس من public.dashboard_note_failure بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_note_failure'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.dashboard_note_failure(p_kind text, p_account_key text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_ip    text := public.dashboard_ip_key();
  v_key   text := left(coalesce(p_account_key, ''), 120);
  v_count integer;
  v_wait  interval;
begin
  insert into public.dashboard_login_attempts (kind, account_key, ip_key, failed_count)
  values (p_kind, v_key, v_ip, 1)
  on conflict (kind, account_key, ip_key) do update
    set failed_count = public.dashboard_login_attempts.failed_count + 1,
        last_failed_at = now()
  returning failed_count into v_count;

  v_wait := case
    when v_count >= 40 then interval '60 minutes'
    when v_count >= 20 then interval '15 minutes'
    when v_count >= 10 then interval '5 minutes'
    when v_count >= 5  then interval '1 minute'
    else null
  end;

  if v_wait is not null then
    update public.dashboard_login_attempts
       set blocked_until = now() + v_wait
     where kind = p_kind and account_key = v_key and ip_key = v_ip;
  end if;
end;
$function$;

-- ----------------------------------------------------------------------------
-- 10) صفحة الشكوى: حدود أشد على الجهاز والفرع
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.submit_complaint بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','integer','text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'submit_complaint'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.submit_complaint(p_token text, p_rating integer DEFAULT NULL::integer, p_reason text DEFAULT NULL::text, p_body text DEFAULT NULL::text, p_phone text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch    public.branches;
  v_rating    smallint;
  v_reason    text := nullif(trim(coalesce(p_reason, '')), '');
  v_body      text := nullif(trim(coalesce(p_body, '')), '');
  v_phone     text := nullif(trim(coalesce(p_phone, '')), '');
  v_ip        text := public.request_ip();
  v_recent    integer;
  v_duplicate uuid;
  v_new       public.complaints;
begin
  -- التوكن قصير بطبيعته؛ أي حاجة أطول من 64 حرف مش توكن
  if char_length(coalesce(p_token, '')) > 64 then
    return jsonb_build_object('ok', false, 'error', 'الرابط مش مظبوط.');
  end if;

  -- الحد لكل جهاز: 10 في 10 دقايق، و20 في الساعة، على كل الفروع
  if not public.rate_ok(v_ip, 'complaint', 10, 600) then
    return jsonb_build_object('ok', false, 'error', 'وصلتنا شكاوى كتير من الجهاز ده دلوقتي. جرّب بعد شوية.');
  end if;

  if not public.rate_ok(v_ip, 'complaint_hour', 20, 3600) then
    return jsonb_build_object('ok', false, 'error', 'وصلتنا شكاوى كتير من الجهاز ده دلوقتي. جرّب بعد شوية.');
  end if;

  select * into v_branch
  from public.branches b
  where b.complaint_token = nullif(trim(p_token), '');

  if not found then
    return jsonb_build_object('ok', false, 'error', 'الرابط مش مظبوط.');
  end if;

  if p_rating is null then
    v_rating := null;
  elsif p_rating between 1 and 5 then
    v_rating := p_rating::smallint;
  else
    return jsonb_build_object('ok', false, 'error', 'التقييم لازم من 1 لـ 5.');
  end if;

  if v_reason is not null and v_reason not in ('food', 'service', 'wait', 'clean', 'price', 'other') then
    return jsonb_build_object('ok', false, 'error', 'السبب مش معروف.');
  end if;

  if v_body is not null and char_length(v_body) > 1000 then
    v_body := left(v_body, 1000);
  end if;

  if v_phone is not null and char_length(v_phone) > 20 then
    v_phone := left(v_phone, 20);
  end if;

  if v_rating is null and v_reason is null and v_body is null then
    return jsonb_build_object('ok', false, 'error', 'اكتب لنا حاجة صغيرة الأول.');
  end if;

  -- حد الفرع: 10 شكاوى في 10 دقايق (زي الأول، عشان المطعم المشغول ما يتقفلش)
  select count(*) into v_recent
  from public.complaints c
  where c.branch_id = v_branch.id
    and c.created_at > now() - interval '10 minutes';

  if v_recent >= 10 then
    return jsonb_build_object('ok', false, 'error', 'وصلتنا شكاوى كتير دلوقتي. جرّب بعد شوية.');
  end if;

  select c.id into v_duplicate
  from public.complaints c
  where c.branch_id = v_branch.id
    and coalesce(c.rating, 0) = coalesce(v_rating, 0)
    and coalesce(c.reason, '') = coalesce(v_reason, '')
    and coalesce(c.body, '') = coalesce(v_body, '')
    and coalesce(c.phone, '') = coalesce(v_phone, '')
    and c.created_at > now() - interval '2 minutes'
  order by c.created_at desc
  limit 1;

  if found then
    return jsonb_build_object('ok', true, 'duplicate', true, 'id', v_duplicate);
  end if;

  insert into public.complaints (shop_id, branch_id, rating, reason, body, phone)
  values (v_branch.shop_id, v_branch.id, v_rating, v_reason, v_body, v_phone)
  returning * into v_new;

  return jsonb_build_object('ok', true, 'duplicate', false, 'id', v_new.id, 'created_at', v_new.created_at);
end;
$function$;

-- ----------------------------------------------------------------------------
-- 11) أقصى 10 جلسات مفتوحة للحساب أو الفرع، والأقدم بيتقفل لوحده
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_sessions_trim بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_sessions_trim'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_sessions_trim()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_keep integer := 10;
begin
  if new.kind = 'owner' and new.owner_account_id is not null then
    update public.dashboard_sessions s
       set revoked_at = now()
     where s.owner_account_id = new.owner_account_id
       and s.revoked_at is null
       and s.id <> new.id
       and s.id not in (
         select t.id
         from public.dashboard_sessions t
         where t.owner_account_id = new.owner_account_id
           and t.revoked_at is null
         order by t.created_at desc
         limit v_keep
       );
  elsif new.kind = 'branch' and new.branch_id is not null then
    update public.dashboard_sessions s
       set revoked_at = now()
     where s.branch_id = new.branch_id
       and s.revoked_at is null
       and s.id <> new.id
       and s.id not in (
         select t.id
         from public.dashboard_sessions t
         where t.branch_id = new.branch_id
           and t.revoked_at is null
         order by t.created_at desc
         limit v_keep
       );
  end if;

  return new;
end;
$function$;

drop trigger if exists dashboard_sessions_trim on public.dashboard_sessions;
create trigger dashboard_sessions_trim
  after insert on public.dashboard_sessions
  for each row execute function public.dashboard_sessions_trim();

-- دالة الـ trigger بتاعة تقفيل الجلسات القديمة: مش للنداء من بره
revoke execute on function public.dashboard_sessions_trim() from anon, authenticated, public;



-- ============================================================================
-- [26/36] egsoft-dashboard-public-links.sql
-- روابط المنيو والدليفري وأكواد الطاولات لكل فرع في نداء واحد
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — روابط الموقع العامة
-- ملف تكميلي، آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) menu_delivery_url: رابط الدليفري/التيك أواي الثابت للفرع
--   2) public_home: صفحة الجذر بتسأل عليها: اسم المحل ورابط الدليفري
--   3) dashboard_public_links: اللوحة بتعرض منه الرابطين وأكواد الطاولات
--
-- القاعدة اللي الملف ده موجود عشانها:
--   • رابط الطاولة (/t/<token>) بيخص طاولة واحدة، وبيتطبع على ورقة.
--   • رابط الدليفري (/menu/<slug>/order) رابط دايم بيتنشر على السوشيال،
--     ومفيهوش أي حاجة عن الطاولات.
--   • الجذر ما بيخمّنش طاولة: بيسأل الدالة دي عن المحل العام بس.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1) إعدادات: أنهي فرع هو واجهة الموقع (لو الموقع فيه أكتر من محل)
--    فاضي = الفرع المنشور الوحيد لو فيه واحد بس.
-- ----------------------------------------------------------------------------
insert into public.app_settings (key, value)
values ('public_shop_slug', '')
on conflict (key) do nothing;

-- ----------------------------------------------------------------------------
-- 2) رابط الدليفري: نفس رابط المنيو + /order
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.menu_delivery_url بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'menu_delivery_url'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.menu_delivery_url(p_slug text)
 returns text
 language sql
 stable
 security definer
 set search_path to ''
as $function$
  select case
    when coalesce(btrim(p_slug), '') = '' then null
    else public.menu_url(p_slug) || '/order'
  end
$function$;

revoke all on function public.menu_delivery_url(text) from public, anon, authenticated;
grant execute on function public.menu_delivery_url(text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 3) صفحة الجذر: المحل اللي بيستقبل الدليفري على الموقع ده
--    بترجّع ok=false لو مفيش فرع منشور، والصفحة بتقول للزائر يمسح كود الطاولة.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.public_home بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'public_home'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.public_home()
 returns jsonb
 language plpgsql
 stable
 security definer
 set search_path to ''
as $function$
declare
  v_slug   text;
  v_branch public.branches;
  v_shops  integer;
begin
  select nullif(btrim(coalesce((select s.value from public.app_settings s where s.key = 'public_shop_slug'), '')), '')
  into v_slug;

  if v_slug is not null then
    select b.* into v_branch
    from public.branches b
    where b.menu_slug = v_slug;

    if v_branch.id is null then
      select b.* into v_branch
      from public.menu_slug_aliases a
      join public.branches b on b.id = a.branch_id
      where a.slug = v_slug;
    end if;
  end if;

  -- مفيش فرع مظبوط في الإعدادات: بناخد الفرع المنشور الوحيد لو مفيش غيره
  if v_branch.id is null then
    select count(*) into v_shops
    from public.branches b
    join public.menus m on m.branch_id = b.id
    where m.is_published = true
      and b.menu_slug is not null;

    if v_shops = 1 then
      select b.* into v_branch
      from public.branches b
      join public.menus m on m.branch_id = b.id
      where m.is_published = true
        and b.menu_slug is not null
      limit 1;
    end if;
  end if;

  if v_branch.id is null then
    return jsonb_build_object('ok', false);
  end if;

  return jsonb_build_object(
    'ok', true,
    'shop_name', coalesce((select s.name from public.shops s where s.id = v_branch.shop_id), ''),
    'branch_name', v_branch.name,
    'menu_slug', v_branch.menu_slug,
    'menu_url', public.menu_url(v_branch.menu_slug),
    'delivery_url', public.menu_delivery_url(v_branch.menu_slug)
  );
end;
$function$;

revoke all on function public.public_home() from public, anon, authenticated;
grant execute on function public.public_home() to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 4) اللوحة: الرابطان وأكواد الطاولات لكل فرع، في نداء واحد
--    مش stable: فحص الجلسة بيكتب last_used_at، والدالة اللي بتكتب ما ينفعش
--    تتنادى من جوه معاملة قراءة بس (PostgREST بيرفضها).
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_public_links بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_public_links'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_public_links(p_token text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_ids uuid[] := public.dashboard_scoped_branch_ids(p_token, null);
begin
  return coalesce((
    select jsonb_agg(
             jsonb_build_object(
               'id', b.id,
               'name', b.name,
               'menu_slug', b.menu_slug,
               'menu_url', case when b.menu_slug is null then null else public.menu_url(b.menu_slug) end,
               'delivery_url', public.menu_delivery_url(b.menu_slug),
               'is_published', coalesce(m.is_published, false),
               'tables', coalesce((
                 select jsonb_agg(
                          jsonb_build_object(
                            'id', d.id,
                            'label', d.label,
                            'is_active', d.is_active,
                            'table_url', public.table_url(d.qr_token)
                          ) order by
                            -- أرقام الطاولات بتترتب رقميًا: 2 قبل 10
                            case when d.label ~ '^[0-9]+$' then lpad(d.label, 6, '0') else d.label end
                        )
                 from public.dining_tables d
                 where d.branch_id = b.id
                   and d.is_active = true
               ), '[]'::jsonb)
             )
             order by b.created_at
           )
    from public.branches b
    left join public.menus m on m.branch_id = b.id
    where b.id = any(v_ids)
  ), '[]'::jsonb);
end;
$function$;

revoke all on function public.dashboard_public_links(text) from public, anon, authenticated;
grant execute on function public.dashboard_public_links(text) to anon, authenticated, service_role;



-- ============================================================================
-- [27/36] egsoft-dashboard-site-url.sql
-- عنوان الموقع: اللوحة بتقول للمشروع عنوانه أول دخول
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — عنوان الموقع على النت
-- ملف تكميلي، آمن لو اتنفّذ أكتر من مرة.
--
-- المشكلة اللي بيحلها: روابط المنيو وأكواد الطاولات وروابط الدليفري كلها بتتبني
-- من صف واحد في app_settings اسمه public_site_url. المشروع الجديد ما بيعرفش
-- عنوان موقعه، والملف اللي بيبني المشروع بيسيبه فاضي — فالأكواد بتطلع من غير رابط.
--
-- الحل: اللوحة نفسها بتقول للمشروع عنوانها أول مرة المالك بيدخل. هي عارفة
-- عنوانها من المتصفح، ومحتاجة الجلسة بس. لو العنوان اتغيّر (انتقل الموقع على
-- عنوان جديد) بتتحدّث لوحدها أول دخول بعده.
--
-- مش betrusted من المتصفح على طول: العنوان لازم يبقى http(s) لعنوان معروف،
-- والتحديث بيتسجل في app_settings.updated_at.
-- ============================================================================

-- حارس: نسخة واحدة بس من public.dashboard_set_public_site_url بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_set_public_site_url'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_set_public_site_url(p_token text, p_url text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_ids     uuid[] := public.dashboard_scoped_branch_ids(p_token, null);
  v_url     text   := rtrim(btrim(coalesce(p_url, '')), '/');
  v_current text;
begin
  if v_ids is null or cardinality(v_ids) = 0 then
    return jsonb_build_object('ok', false, 'error', 'الجلسة انتهت. سجّل الدخول تاني.');
  end if;

  if v_url !~* '^https?://[a-z0-9]([a-z0-9.-]*[a-z0-9])?(:[0-9]{1,5})?$' then
    return jsonb_build_object('ok', false, 'error', 'عنوان الموقع لازم يبدأ بـ https:// ويكون عنوان موقع صح.');
  end if;

  select coalesce(s.value, '') into v_current
  from public.app_settings s
  where s.key = 'public_site_url';

  if rtrim(btrim(coalesce(v_current, '')), '/') = v_url then
    return jsonb_build_object('ok', true, 'url', v_url, 'changed', false);
  end if;

  insert into public.app_settings (key, value, updated_at)
  values ('public_site_url', v_url, now())
  on conflict (key) do update set value = excluded.value, updated_at = now();

  return jsonb_build_object('ok', true, 'url', v_url, 'changed', true);
end;
$function$;

revoke all on function public.dashboard_set_public_site_url(text, text) from public, anon, authenticated;
grant execute on function public.dashboard_set_public_site_url(text, text) to anon, authenticated, service_role;



-- ============================================================================
-- [28/36] egsoft-dashboard-site-paths.sql
-- مسارات حقيقية (/table، /order، /owner) بدل الـ#
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — مسارات الموقع الحقيقية
-- ملف تكميلي، آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيغيّره:
--   1) روابط الموقع بقت مسارات حقيقية بدل الـ#:
--        /table/<token>   صفحة الطاولة (طاولة واحدة بس)
--        /order/<slug>    الدليفري والتيك أواي للمحل
--        /menu/<slug>     صفحة المنيو
--        /c/<token>       صفحة الشكوى
--        /owner           لوحة المالك
--      الأكواد القديمة (#/t/... و #/menu/.../order) لسه شغالة: الموقع بيحوّلها
--      للمسارات الجديدة أول ما تفتح، فالأكواد اللي اتطبع قبل كده ما بتبوظش.
--   2) public_site_base() بقت بتقرا عنوان الموقع من app_settings.public_site_url
--      بدل عنوان ثابت في الكود، فأي مشروع جديد بيطبع روابطه هو.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 0) عنوان الموقع: من الإعدادات، مش من الكود
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.public_site_base بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'public_site_base'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.public_site_base()
returns text
language sql
stable
security definer
set search_path to ''
as $function$
  select rtrim(coalesce((select s.value from public.app_settings s where s.key = 'public_site_url'), ''), '/')
$function$;

grant execute on function public.public_site_base() to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 1) روابط المنيو والدليفري
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.menu_url بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'menu_url'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.menu_url(p_slug text)
 returns text
 language sql
 stable
 security definer
 set search_path to ''
as $function$
  select case
    when coalesce(btrim(p_slug), '') = '' then null
    else public.public_site_base() || '/menu/' || p_slug
  end
$function$;

-- حارس: نسخة واحدة بس من public.menu_delivery_url بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'menu_delivery_url'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.menu_delivery_url(p_slug text)
 returns text
 language sql
 stable
 security definer
 set search_path to ''
as $function$
  select case
    when coalesce(btrim(p_slug), '') = '' then null
    else public.public_site_base() || '/order/' || p_slug
  end
$function$;

-- ----------------------------------------------------------------------------
-- 2) رابط الطاولة: /table/<token>
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.table_url بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'table_url'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.table_url(p_token text)
 returns text
 language sql
 stable
 security definer
 set search_path to ''
as $function$
  select public.public_site_base() || '/table/' || coalesce(p_token, '')
$function$;

revoke all on function public.menu_url(text) from public, anon, authenticated;
revoke all on function public.menu_delivery_url(text) from public, anon, authenticated;
revoke all on function public.table_url(text) from public, anon, authenticated;
grant execute on function public.menu_url(text) to anon, authenticated, service_role;
grant execute on function public.menu_delivery_url(text) to anon, authenticated, service_role;
grant execute on function public.table_url(text) to service_role;



-- ============================================================================
-- [29/36] egsoft-dashboard-drawer.sql
-- درج الكاشير: فتح وقفل لكل يوم، ورفعه من التطبيق
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — درج الكاشير
-- ملف تكميلي، آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) جدول drawer_sessions: فتح وقفل الدرج لكل فرع في كل يوم تشغيلي
--   2) ingest_drawer: التطبيق بيرفع فتح الدرج، والمعدود عند القفل
--   3) إعادة تعريف dashboard_ops: بترجّع الدرج مع الحضور
--
-- القاعدة اللي الملف ده موجود عشانها:
--   اللوحة ما تقولش «مفيش درج مفتوح» لما تكون ببساطة ما استلمتش بيانات الدرج.
--   الصف هنا وجوده معناه إن التطبيق بعت. غيابه معناه «مفيش بيانات»، مش «مفيش درج».
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1) صف واحد لكل فرع في كل يوم تشغيلي
-- ----------------------------------------------------------------------------
create table if not exists public.drawer_sessions (
  id                uuid primary key default gen_random_uuid(),
  shop_id           uuid not null references public.shops (id) on delete cascade,
  branch_id         uuid not null references public.branches (id) on delete cascade,
  business_date     date not null,

  opened_at         timestamptz,
  opened_by         text,
  opening_float     numeric(14, 2),

  -- المتوقع في الدرج لحظة القفل: كاش المبيعات + العهدة - المصروفات النقدية
  expected          numeric(14, 2),
  -- اللي الكاشير عده فعليًا
  counted           numeric(14, 2),

  closed_at         timestamptz,
  closed_by         text,
  note              text,

  source_machine_id text,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),

  constraint drawer_sessions_branch_day_unique unique (branch_id, business_date)
);

alter table public.drawer_sessions enable row level security;
revoke all on public.drawer_sessions from public, anon, authenticated;
grant all on public.drawer_sessions to service_role;

comment on table public.drawer_sessions is
  'درج الكاشير: فتح وقفل لكل فرع في اليوم التشغيلي. الصف بيتكتب من تطبيق الفرع بس.';
comment on column public.drawer_sessions.expected is
  'المتوقع في الدرج لحظة القفل. null = التطبيق ما بعتش الرقم ده لسه.';
comment on column public.drawer_sessions.counted is
  'المعدود فعليًا. null = لسه ما اتقفلش.';

create index if not exists drawer_sessions_branch_date_idx
  on public.drawer_sessions (branch_id, business_date desc);

-- ----------------------------------------------------------------------------
-- 2) رفع الدرج من تطبيق الفرع
--    بيتنادى: عند فتح الدرج، وعند القفل، وكل رفعة ساعة (نفس الحالة، upsert).
--    أي حقل مش موجود في p_drawer بيسيب قيمته القديمة زي ما هي.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.ingest_drawer بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','date','jsonb','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'ingest_drawer'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.ingest_drawer(
  p_branch_id      uuid,
  p_ingest_key     text,
  p_business_date  date,
  p_drawer         jsonb,
  p_machine_id     text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_branch public.branches;
  v_date   date;
  v_data   jsonb := coalesce(p_drawer, '{}'::jsonb);
  v_id     uuid;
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

  v_date := coalesce(p_business_date, (now() at time zone v_branch.timezone)::date);

  insert into public.drawer_sessions as d (
    shop_id, branch_id, business_date,
    opened_at, opened_by, opening_float,
    expected, counted, closed_at, closed_by, note,
    source_machine_id, updated_at
  )
  values (
    v_branch.shop_id, v_branch.id, v_date,
    nullif(v_data ->> 'opened_at', '')::timestamptz,
    nullif(v_data ->> 'opened_by', ''),
    nullif(v_data ->> 'opening_float', '')::numeric,
    nullif(v_data ->> 'expected', '')::numeric,
    nullif(v_data ->> 'counted', '')::numeric,
    nullif(v_data ->> 'closed_at', '')::timestamptz,
    nullif(v_data ->> 'closed_by', ''),
    nullif(v_data ->> 'note', ''),
    nullif(trim(coalesce(p_machine_id, '')), ''),
    now()
  )
  on conflict (branch_id, business_date) do update set
    opened_at         = coalesce(excluded.opened_at, d.opened_at),
    opened_by         = coalesce(excluded.opened_by, d.opened_by),
    opening_float     = coalesce(excluded.opening_float, d.opening_float),
    expected          = coalesce(excluded.expected, d.expected),
    counted           = coalesce(excluded.counted, d.counted),
    closed_at         = coalesce(excluded.closed_at, d.closed_at),
    closed_by         = coalesce(excluded.closed_by, d.closed_by),
    note              = coalesce(excluded.note, d.note),
    source_machine_id = coalesce(excluded.source_machine_id, d.source_machine_id),
    updated_at        = now()
  returning d.id into v_id;

  update public.branches set last_seen_at = now() where id = v_branch.id;

  return jsonb_build_object('ok', true, 'drawer_id', v_id, 'business_date', v_date);
end;
$function$;

revoke all on function public.ingest_drawer(uuid, text, date, jsonb, text) from public;
grant execute on function public.ingest_drawer(uuid, text, date, jsonb, text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 3) dashboard_ops: الحضور والدرج مع بعض
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.dashboard_ops بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','uuid[]','date'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_ops'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_ops(
  p_token      text,
  p_branch_ids uuid[],
  p_work_date  date
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ids uuid[] := public.dashboard_scoped_branch_ids(p_token, p_branch_ids);
begin
  return jsonb_build_object(
    'staff', coalesce((
      select jsonb_agg(to_jsonb(s) order by s.name)
      from public.staff s
      where s.branch_id = any(v_ids)
        and s.is_active = true
    ), '[]'::jsonb),
    'attendance', coalesce((
      select jsonb_agg(to_jsonb(a))
      from public.attendance a
      where a.branch_id = any(v_ids)
        and a.work_date = p_work_date
    ), '[]'::jsonb),
    'drawer', coalesce((
      select jsonb_agg(to_jsonb(d))
      from public.drawer_sessions d
      where d.branch_id = any(v_ids)
        and d.business_date = p_work_date
    ), '[]'::jsonb)
  );
end;
$$;

revoke all on function public.dashboard_ops(text, uuid[], date) from public;
grant execute on function public.dashboard_ops(text, uuid[], date) to anon, authenticated, service_role;



-- ============================================================================
-- [30/36] egsoft-dashboard-discounts.sql
-- 
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — إجمالي الخصومات
-- ملف تكميلي، آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) عمود discounts_total على hourly_summaries (من غير default: null = مش مبعوت)
--   2) إعادة تعريف ingest_hourly_summary: بتقرا discounts_total من الرفع
--
-- القاعدة اللي الملف ده موجود عشانها:
--   الخصم مش صفر لما الفرع ما يبعتوش. العمود null، واللوحة بتقول
--   «الفرع ما بعتش إجمالي الخصومات» بدل ما تعرض صفر كأنه محسوب.
-- ============================================================================

alter table public.hourly_summaries
  add column if not exists discounts_total numeric(14, 2);

-- حارس: نسخة واحدة بس من public.ingest_hourly_summary بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','timestamp with time zone','jsonb','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'ingest_hourly_summary'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

CREATE OR REPLACE FUNCTION public.ingest_hourly_summary(p_branch_id uuid, p_ingest_key text, p_bucket_hour timestamp with time zone, p_payload jsonb, p_machine_id text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  v_discounts_total numeric(14, 2);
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

  perform public.assert_branch_device(v_branch.id, p_machine_id);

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

  -- إجمالي الخصومات: null يعني الفرع ما بعتش الرقم، وده مش صفر
  v_discounts_total := nullif(v_payload ->> 'discounts_total', '')::numeric;

  v_date := coalesce(
    nullif(v_payload ->> 'business_date', '')::date,
    (coalesce(p_bucket_hour, now()) at time zone v_branch.timezone)::date
  );

  insert into public.hourly_summaries as s (
    shop_id, branch_id, bucket_hour, business_date,
    sales_total, orders_count,
    cash_total, card_total, wallet_total,
    cancelled_orders, cancelled_amount, open_tables, running_delivery,
    top_items, expenses, expenses_total, discounts_total,
    returns_count, returns_amount, returns_items,
    collected_total, delivery_commissions_total,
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
    v_top_items, v_expenses, v_expenses_total, v_discounts_total,
    v_returns_count, v_returns_amount, v_returns,
    coalesce(nullif(v_payload ->> 'collected_total', '')::numeric, 0),
    coalesce(nullif(v_payload ->> 'delivery_commissions_total', '')::numeric, 0),
    -- بدل ما نخزّن نسخة كاملة من الرفع (كانت نص حجم الصف)، بنحفظ حاجة صغيرة للفحص بس
    jsonb_build_object('currency', v_currency, 'business_date', v_date, 'payload_version', 2),
    now()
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
    discounts_total  = coalesce(excluded.discounts_total, s.discounts_total),
    returns_count    = excluded.returns_count,
    returns_amount   = excluded.returns_amount,
    returns_items    = excluded.returns_items,
    collected_total  = excluded.collected_total,
    delivery_commissions_total = excluded.delivery_commissions_total,
    payload          = excluded.payload,
    updated_at       = now()
  returning s.id into v_id;

  update public.branches
     set last_seen_at = now(),
         owner_username = coalesce(lower(nullif(trim(v_payload->>'owner_username'), '')), owner_username),
         owner_new_account = coalesce((v_payload->>'owner_new_account')::boolean, owner_new_account)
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
$function$;

revoke all on function public.ingest_hourly_summary(p_branch_id uuid, p_ingest_key text, p_bucket_hour timestamp with time zone, p_payload jsonb, p_machine_id text) from public;
grant execute on function public.ingest_hourly_summary(p_branch_id uuid, p_ingest_key text, p_bucket_hour timestamp with time zone, p_payload jsonb, p_machine_id text) to anon, authenticated, service_role;



-- ============================================================================
-- [31/36] egsoft-dashboard-complaints-session.sql
-- 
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

-- حارس: نسخة واحدة بس من public.dashboard_complaints بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','integer'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_complaints'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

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

-- حارس: نسخة واحدة بس من public.dashboard_complaint_read بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','uuid'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_complaint_read'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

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



-- ============================================================================
-- [32/36] egsoft-dashboard-menu-slugs.sql
-- عنوان المنيو المقروء، والرابط القديم يفضل شغال
-- ============================================================================

-- ============================================================================
-- 26) عناوين منيو مقروءة: اسم المحل + menu، والرابط القديم يفضل شغال
--
--   1) menu_slug_aliases: العناوين القديمة، كل واحد بيشاور على فرعه
--   2) slugify_menu_name: اسم المحل بالحروف اللاتينية (العربي بيتكتب زي ما بيتكتب)
--   3) readable_menu_slug: عنوان مقروء وفريد، وإلا null
--   4) ensure_menu_slug: بقى بيبدأ بالعنوان المقروء، والعشوائي احتياطي بس
--   5) menu_alias_target: صفحة المنيو بتسأل بيها لو العنوان قديم
--   6) dashboard_menu_slug_check / dashboard_set_menu_slug: المالك يغيّر العنوان
--   7) regenerate_menu_slug: بيفضل مقروء، بس بزيدة عشوائية
--   8) تحويل الفروع اللي عندها عنوان عشوائي لعنوان مقروء، والقديم يتسجل alias
--
-- آمن التكرار: تشغيله أكتر من مرة بيوصل لنفس النتيجة.
-- القاعدة اللي بنحافظ عليها: عنوان المنيو اللي اتطبع على QR مايبوظش. أي تغيير
-- بيسجّل القديم في menu_slug_aliases، والصفحة بتلاقيه وبتفتح المنيو عادي.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1) العناوين القديمة
-- ----------------------------------------------------------------------------
create table if not exists public.menu_slug_aliases (
  slug       text primary key,
  branch_id  uuid not null references public.branches (id) on delete cascade,
  created_at timestamptz not null default now()
);

alter table public.menu_slug_aliases enable row level security;

-- مفيش سياسات: الجدول بيتقري من الدوال security definer بس،
-- فمحدش يقدر يقرا عناوين فروع مش بتاعته.

revoke all on table public.menu_slug_aliases from public, anon, authenticated;

-- ----------------------------------------------------------------------------
-- 2) اسم المحل → حروف لاتينية صغيرة وأرقام وشرطات
--    العربي بيتحوّل زي ما القارئ بيكتبه: ش = sh، خ = kh، ج = g (مصري)، إلخ.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.slugify_menu_name بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'slugify_menu_name'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.slugify_menu_name(p_name text)
returns text
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v text := lower(coalesce(p_name, ''));
begin
  -- الحروف اللي بتتكتب بحرفين
  v := replace(v, 'ش', 'sh');
  v := replace(v, 'خ', 'kh');
  v := replace(v, 'ث', 'th');
  v := replace(v, 'ذ', 'dh');
  v := replace(v, 'غ', 'gh');
  -- حروف بتتكتب بحرف واحد
  v := replace(v, 'ا', 'a');
  v := replace(v, 'أ', 'a');
  v := replace(v, 'إ', 'e');
  v := replace(v, 'آ', 'aa');
  v := replace(v, 'ب', 'b');
  v := replace(v, 'ت', 't');
  v := replace(v, 'ج', 'g');
  v := replace(v, 'ح', 'h');
  v := replace(v, 'د', 'd');
  v := replace(v, 'ر', 'r');
  v := replace(v, 'ز', 'z');
  v := replace(v, 'س', 's');
  v := replace(v, 'ص', 's');
  v := replace(v, 'ض', 'd');
  v := replace(v, 'ط', 't');
  v := replace(v, 'ظ', 'z');
  v := replace(v, 'ع', 'a');
  v := replace(v, 'ف', 'f');
  v := replace(v, 'ق', 'q');
  v := replace(v, 'ك', 'k');
  v := replace(v, 'ل', 'l');
  v := replace(v, 'م', 'm');
  v := replace(v, 'ن', 'n');
  v := replace(v, 'ه', 'h');
  v := replace(v, 'ة', 'a');
  v := replace(v, 'و', 'w');
  v := replace(v, 'ؤ', 'o');
  v := replace(v, 'ي', 'y');
  v := replace(v, 'ى', 'a');
  v := replace(v, 'ئ', 'e');
  v := replace(v, 'ء', '');
  v := replace(v, 'ـ', '');

  -- التشكيل والتطويل بيتشالوا، والأرقام العربية بتبقى لاتينية
  v := regexp_replace(v, '[ًٌٍَُِّْـ]', '', 'g');
  v := translate(v, '٠١٢٣٤٥٦٧٨٩', '0123456789');

  -- أي حاجة مش حرف لاتيني أو رقم بتبقى شرطة، والشرطات الزيادة بتتشال
  v := regexp_replace(v, '[^a-z0-9]+', '-', 'g');
  v := regexp_replace(v, '-+', '-', 'g');
  v := regexp_replace(v, '(^-+|-+$)', '', 'g');

  return v;
end;
$function$;

revoke all on function public.slugify_menu_name(text) from public, anon, authenticated;
grant execute on function public.slugify_menu_name(text) to service_role;

-- ----------------------------------------------------------------------------
-- 3) عنوان مقروء لفرع: اسم المحل + menu، وبزيدة رقم لو مش فاضي
--    بيرجّع null لو اسم المحل ما فيهوش أي حاجة تنفع (ساعتها العشوائي هو الحل)
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.readable_menu_slug بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'readable_menu_slug'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.readable_menu_slug(p_branch_id uuid)
returns text
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_base text;
  v_try  text;
  v_n    integer := 1;
begin
  select public.slugify_menu_name(coalesce(s.name, ''))
    into v_base
  from public.branches b
  join public.shops s on s.id = b.shop_id
  where b.id = p_branch_id;

  if v_base is null or v_base = '' then
    return null;
  end if;

  v_try := v_base || '-menu';

  loop
    exit when not exists (
      select 1 from public.branches b where b.menu_slug = v_try and b.id <> p_branch_id
    ) and not exists (
      select 1 from public.menu_slug_aliases a where a.slug = v_try
    );

    v_n := v_n + 1;
    if v_n > 50 then
      return null;
    end if;
    v_try := v_base || '-menu-' || v_n;
  end loop;

  return v_try;
end;
$function$;

revoke all on function public.readable_menu_slug(uuid) from public, anon, authenticated;
grant execute on function public.readable_menu_slug(uuid) to service_role;

-- ----------------------------------------------------------------------------
-- 4) ensure_menu_slug: العنوان المقروء الأول، والعشوائي لو الاسم ما ينفعش
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.ensure_menu_slug بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'ensure_menu_slug'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.ensure_menu_slug(p_branch_id uuid)
 returns text
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_slug text;
  v_try  text;
begin
  select b.menu_slug into v_slug from public.branches b where b.id = p_branch_id;
  if v_slug is not null then
    return v_slug;
  end if;

  v_try := public.readable_menu_slug(p_branch_id);

  if v_try is null then
    loop
      v_try := public.new_menu_slug();
      exit when not exists (select 1 from public.branches b where b.menu_slug = v_try)
        and not exists (select 1 from public.menu_slug_aliases a where a.slug = v_try);
    end loop;
  end if;

  update public.branches set menu_slug = v_try where id = p_branch_id and menu_slug is null;
  select b.menu_slug into v_slug from public.branches b where b.id = p_branch_id;
  return v_slug;
end;
$function$;

revoke all on function public.ensure_menu_slug(uuid) from public, anon, authenticated;
grant execute on function public.ensure_menu_slug(uuid) to service_role;

-- ----------------------------------------------------------------------------
-- 5) صفحة المنيو: لو العنوان قديم، بنلاقي الفرع ونرجّع عنوانه الحالي
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.menu_alias_target بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'menu_alias_target'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.menu_alias_target(p_slug text)
returns text
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_slug text := lower(trim(coalesce(p_slug, '')));
  v_target text;
begin
  if v_slug = '' then
    return null;
  end if;

  -- عنوان شغال زي ما هو؟
  select b.menu_slug into v_target from public.branches b where b.menu_slug = v_slug;
  if found then
    return v_target;
  end if;

  -- عنوان قديم؟ نرجّع عنوان الفرع الحالي
  select b.menu_slug into v_target
  from public.menu_slug_aliases a
  join public.branches b on b.id = a.branch_id
  where a.slug = v_slug;

  return v_target;
end;
$function$;

revoke all on function public.menu_alias_target(text) from public;
grant execute on function public.menu_alias_target(text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 6) المالك: يشوف العنوان ويكتب واحد بنفسه
-- ----------------------------------------------------------------------------

-- فحص إن العنوان فاضي ومقبول، من غير ما نحفظ حاجة
-- حارس: نسخة واحدة بس من public.dashboard_menu_slug_check بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_menu_slug_check'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_menu_slug_check(p_token text, p_slug text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_session public.dashboard_sessions;
  v_slug    text := lower(trim(coalesce(p_slug, '')));
begin
  if coalesce(btrim(p_token), '') = '' then
    raise exception 'الجلسة مطلوبة، سجّل دخول تاني' using errcode = '28000';
  end if;

  select * into v_session
  from public.dashboard_sessions s
  where s.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
    and s.revoked_at is null
    and s.expires_at > now();

  if not found then
    raise exception 'الجلسة انتهت، سجّل دخول تاني' using errcode = '28000';
  end if;

  if v_slug = '' then
    return jsonb_build_object('ok', false, 'error', 'اكتب عنوان الأول.');
  end if;

  if v_slug !~ '^[a-z0-9][a-z0-9-]{1,38}[a-z0-9]$' then
    return jsonb_build_object(
      'ok', false,
      'error', 'العنوان بحروف إنجليزية صغيرة وأرقام وشرطة بس، من ٣ لـ ٤٠ حرف، وما يبدأش ولا ينتهي بشرطة.'
    );
  end if;

  if exists (select 1 from public.branches b where b.menu_slug = v_slug)
     or exists (select 1 from public.menu_slug_aliases a where a.slug = v_slug) then
    return jsonb_build_object('ok', false, 'taken', true, 'error', 'العنوان ده محجوز لفرع تاني.');
  end if;

  return jsonb_build_object('ok', true, 'slug', v_slug);
end;
$function$;

revoke all on function public.dashboard_menu_slug_check(text, text) from public;
grant execute on function public.dashboard_menu_slug_check(text, text) to anon, authenticated, service_role;

-- تغيير العنوان: القديم بيتسجل alias عشان الروابط المطبوعة ما تبوظش
-- حارس: نسخة واحدة بس من public.dashboard_set_menu_slug بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','uuid','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_set_menu_slug'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.dashboard_set_menu_slug(
  p_token     text,
  p_branch_id uuid,
  p_slug      text
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_session public.dashboard_sessions;
  v_branch  public.branches;
  v_slug    text := lower(trim(coalesce(p_slug, '')));
  v_check   jsonb;
begin
  if coalesce(btrim(p_token), '') = '' then
    raise exception 'الجلسة مطلوبة، سجّل دخول تاني' using errcode = '28000';
  end if;

  select * into v_session
  from public.dashboard_sessions s
  where s.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
    and s.revoked_at is null
    and s.expires_at > now();

  if not found then
    raise exception 'الجلسة انتهت، سجّل دخول تاني' using errcode = '28000';
  end if;

  if v_session.kind <> 'owner' then
    return jsonb_build_object('ok', false, 'error', 'الجلسة دي جلسة فرع. ادخل بحساب المالك.');
  end if;

  if not (p_branch_id = any (public.dashboard_session_branch_ids(p_token))) then
    return jsonb_build_object('ok', false, 'error', 'الفرع ده مش على حسابك.');
  end if;

  select * into v_branch from public.branches b where b.id = p_branch_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'الفرع ده مش موجود.');
  end if;

  v_check := public.dashboard_menu_slug_check(p_token, v_slug);
  if not coalesce((v_check ->> 'ok')::boolean, false) then
    return v_check;
  end if;

  if v_branch.menu_slug = v_slug then
    return jsonb_build_object('ok', true, 'menu_slug', v_slug, 'menu_url', public.menu_url(v_slug), 'unchanged', true);
  end if;

  -- القديم بيفضل شغال
  if v_branch.menu_slug is not null then
    insert into public.menu_slug_aliases (slug, branch_id)
    values (v_branch.menu_slug, v_branch.id)
    on conflict (slug) do update set branch_id = excluded.branch_id;
  end if;

  -- لو العنوان الجديد كان مسجل كعنوان قديم لحد، بيتشال عشان ما يبقاش مزدوج
  delete from public.menu_slug_aliases a where a.slug = v_slug;

  update public.branches set menu_slug = v_slug where id = v_branch.id;

  return jsonb_build_object('ok', true, 'menu_slug', v_slug, 'menu_url', public.menu_url(v_slug));
end;
$function$;

revoke all on function public.dashboard_set_menu_slug(text, uuid, text) from public;
grant execute on function public.dashboard_set_menu_slug(text, uuid, text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 7) regenerate_menu_slug: بيحرق الرابط القديم، فالعنوان الجديد مقروء بزيدة عشوائية
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.regenerate_menu_slug بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'regenerate_menu_slug'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.regenerate_menu_slug(p_branch_id uuid)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_slug text;
  v_try  text;
  v_base text;
begin
  select public.slugify_menu_name(coalesce(s.name, ''))
    into v_base
  from public.branches b
  join public.shops s on s.id = b.shop_id
  where b.id = p_branch_id;

  if v_base is null or v_base = '' then
    v_base := 'menu';
  end if;

  loop
    v_try := v_base || '-menu-' || substr(public.new_menu_slug(), 1, 4);
    exit when not exists (select 1 from public.branches b where b.menu_slug = v_try)
      and not exists (select 1 from public.menu_slug_aliases a where a.slug = v_try);
  end loop;

  v_slug := v_try;

  update public.branches set menu_slug = v_slug where id = p_branch_id;

  return jsonb_build_object('ok', true, 'menu_slug', v_slug, 'menu_url', public.menu_url(v_slug));
end;
$function$;

revoke all on function public.regenerate_menu_slug(uuid) from public;
grant execute on function public.regenerate_menu_slug(uuid) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 8) الفروع اللي عندها عنوان عشوائي: عنوان مقروء، والقديم يبقى alias
--    (لو الاسم ما ينفعش، العنوان القديم بيفضل زي ما هو)
-- ----------------------------------------------------------------------------
do $migrate$
declare
  r record;
  v_new text;
begin
  for r in
    select b.id, b.menu_slug
    from public.branches b
    join public.shops s on s.id = b.shop_id
    where b.menu_slug is not null
      and public.slugify_menu_name(coalesce(s.name, '')) <> ''
      and b.menu_slug <> public.slugify_menu_name(coalesce(s.name, '')) || '-menu'
  loop
    v_new := public.readable_menu_slug(r.id);
    continue when v_new is null or v_new = r.menu_slug;

    insert into public.menu_slug_aliases (slug, branch_id)
    values (r.menu_slug, r.id)
    on conflict (slug) do nothing;

    update public.branches set menu_slug = v_new where id = r.id;
  end loop;
end;
$migrate$;



-- ============================================================================
-- [33/36] egsoft-dashboard-order-push.sql
-- إشعار المطبخ بالطلب الجديد فورًا (pg_net)
-- ============================================================================

-- ============================================================================
-- 27) إشعار للعميل لما طلب الترابيزة يتأكد أو ما يوصلش
--
-- الفكرة: العميل بيسجل اشتراك Web Push بعد ما يبعت الطلب (بمفتاحه هو، مش
-- بحساب). وظيفة كل دقيقة بتشوف الطلبات اللي اتقرر عليها واشتراكها لسه ما اتبعتش،
-- وبتنده دالة الموقع (Pages Function) اللي بتوقّع وتبعت الإشعار بنفسها.
--
-- كل ده على الخطة المجانية: pg_cron + pg_net موجودين في Supabase، والإرسال
-- من Pages Function (مجاني)، ومفيش أي خدمة Push مدفوعة.
--
-- آمن التكرار.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 0) pg_net: عشان الداتابيز تقدر تنده دالة الموقع
-- ----------------------------------------------------------------------------
-- على Supabase الامتداد متاح. لو القاعدة مش عليها الامتداد (نسخة محلية مثلًا) بنكمّل
-- من غيره: الجدول والدوال بتتعمل عادي، والإرسال بيرجع خطأ محفوظ بدل ما يوقف الطلب.
do $$
begin
  begin
    create extension if not exists pg_net;
  exception when others then
    raise notice 'pg_net مش متاح على القاعدة دي: إشعارات Push هتشتغل لما الامتداد يتفعّل.';
  end;
end $$;

-- سر بين الداتابيز ودالة الموقع، بيتولد مرة واحدة ويفضل
insert into public.app_settings (key, value)
values ('push_secret', encode(extensions.gen_random_bytes(24), 'hex'))
on conflict (key) do nothing;

-- ----------------------------------------------------------------------------
-- 1) اشتراكات الإشعار
-- ----------------------------------------------------------------------------
create table if not exists public.order_push_subscriptions (
  id          uuid primary key default gen_random_uuid(),
  order_id    uuid not null references public.table_orders (id) on delete cascade,
  endpoint    text not null,
  p256dh      text not null,
  auth        text not null,
  created_at  timestamptz not null default now(),
  sent_at     timestamptz,
  attempts    integer not null default 0,
  unique (order_id)
);

alter table public.order_push_subscriptions enable row level security;

-- مفيش سياسات: الجدول بيتكتب ويتقري من الدوال security definer بس.
-- مفيش أي عميل يقدر يقرا اشتراكات عميل تاني.
revoke all on table public.order_push_subscriptions from public, anon, authenticated;

-- المفتاح العام لـ VAPID: مش سر، المتصفح بيحتاجه عشان يعمل الاشتراك.
-- بيتحط من برّه وقت التنصيب (السكربت بيقراه من غير ما يتحفظ في الريبو).
insert into public.app_settings (key, value)
values ('vapid_public', '')
on conflict (key) do nothing;

-- حارس: نسخة واحدة بس من public.push_public_key بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'push_public_key'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.push_public_key()
returns text
language sql
stable
security definer
set search_path = ''
as $function$
  select coalesce((select s.value from public.app_settings s where s.key = 'vapid_public'), '')
$function$;

revoke all on function public.push_public_key() from public;
grant execute on function public.push_public_key() to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 2) العميل بيسجل اشتراكه بعد ما يبعت الطلب
--    بيتأكد بمفتاح الطلب (client_key) اللي معاه هو بس، زي متابعة الحالة.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.register_order_push بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','text','text','text'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'register_order_push'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.register_order_push(
  p_order_id   uuid,
  p_client_key text,
  p_endpoint   text,
  p_p256dh     text,
  p_auth       text
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_order public.table_orders;
begin
  if coalesce(btrim(p_endpoint), '') = ''
     or coalesce(btrim(p_p256dh), '') = ''
     or coalesce(btrim(p_auth), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'الاشتراك ناقص.');
  end if;

  select * into v_order
  from public.table_orders o
  where o.id = p_order_id
    and o.client_key = coalesce(p_client_key, '');

  if not found then
    return jsonb_build_object('ok', false);
  end if;

  insert into public.order_push_subscriptions (order_id, endpoint, p256dh, auth)
  values (p_order_id, btrim(p_endpoint), btrim(p256dh), btrim(p_auth))
  on conflict (order_id) do update
    set endpoint = excluded.endpoint,
        p256dh   = excluded.p256dh,
        auth     = excluded.auth,
        sent_at  = null,
        attempts = 0;

  return jsonb_build_object('ok', true);
end;
$function$;

revoke all on function public.register_order_push(uuid, text, text, text, text) from public;
grant execute on function public.register_order_push(uuid, text, text, text, text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 3) وظيفة الدقيقة: تبعت الإشعار للطلبات اللي اتقرر عليها
--    مابتلمسش الطلبات اللي لسه مستنية، ومابتكررش الإرسال.
-- ----------------------------------------------------------------------------
-- حارس: نسخة واحدة بس من public.order_push_tick بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array[]::text[];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'order_push_tick'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

create or replace function public.order_push_tick()
returns integer
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_secret text;
  v_site   text;
  v_sent   integer := 0;
  r        record;
begin
  select value into v_secret from public.app_settings where key = 'push_secret';
  select value into v_site   from public.app_settings where key = 'public_site_url';

  if coalesce(v_secret, '') = '' or coalesce(v_site, '') = '' then
    return 0;
  end if;

  -- الطلب اللي وقته خلص ولسه مستني: بيتقفل زي ما صفحة المتابعة بتعمله
  update public.table_orders o
     set status = 'expired', decided_at = now()
   where o.status = 'pending'
     and o.expires_at < now()
     and exists (select 1 from public.order_push_subscriptions s where s.order_id = o.id and s.sent_at is null);

  for r in
    select s.id as sub_id,
           s.endpoint, s.p256dh, s.auth,
           o.id as order_id, o.status, o.total, o.currency, o.app_order_no,
           t.label as table_label, t.qr_token,
           b.name as branch_name
    from public.order_push_subscriptions s
    join public.table_orders o on o.id = s.order_id
    left join public.dining_tables t on t.id = o.table_id
    left join public.branches b on b.id = o.branch_id
    where s.sent_at is null
      and s.attempts < 3
      and s.created_at > now() - interval '1 day'
      and o.status in ('accepted', 'refused', 'expired')
  loop
    perform net.http_post(
      url := rtrim(v_site, '/') || '/api/push-order',
      headers := jsonb_build_object('Content-Type', 'application/json'),
      body := jsonb_build_object(
        'secret', v_secret,
        'endpoint', r.endpoint,
        'keys', jsonb_build_object('p256dh', r.p256dh, 'auth', r.auth),
        'tag', r.order_id,
        'url', rtrim(v_site, '/') || '/#/t/' || coalesce(r.qr_token, ''),
        'title', case r.status
                   when 'accepted' then 'طلبك اتأكد'
                   when 'refused' then 'الطلب ما اتقبلش'
                   else 'الطلب ماوصلش للكاشير'
                 end,
        'body', case r.status
                  when 'accepted' then
                    'المطبخ استلم طلبك' ||
                    case when coalesce(r.app_order_no, '') <> '' then ' — رقم الفاتورة ' || r.app_order_no else '' end
                  when 'refused' then
                    'الطلب ما اتقبلش. كلّم كابتن الصالة لو تحب تطلب حاجة تانية.'
                  else
                    'الطلب ما اتأكدش في الوقت. ارجع لكابتن الصالة أو ابعته تاني من نفس الرابط.'
                end
      )
    );

    update public.order_push_subscriptions
       set sent_at = now(), attempts = attempts + 1
     where id = r.sub_id;

    v_sent := v_sent + 1;
  end loop;

  -- اشتراكات قديمة بلا فايدة: بتتشال بعد يوم
  delete from public.order_push_subscriptions s
  where s.created_at < now() - interval '2 days';

  return v_sent;
end;
$function$;

revoke all on function public.order_push_tick() from public, anon, authenticated;
grant execute on function public.order_push_tick() to service_role;

-- ----------------------------------------------------------------------------
-- 4) الجدولة: كل دقيقة (نفس pg_cron اللي شغال لباقي الوظايف)
-- ----------------------------------------------------------------------------
do $cron$
begin
  if not exists (select 1 from pg_extension where extname = 'pg_cron') then
    raise notice 'pg_cron مش متاح على القاعدة دي: جدولة الإشعارات هتشتغل لما الامتداد يتفعّل.';
    return;
  end if;
  if exists (select 1 from cron.job where jobname = 'order-push-tick') then
    perform cron.unschedule('order-push-tick');
  end if;
  perform cron.schedule('order-push-tick', '* * * * *', 'select public.order_push_tick()');
end;
$cron$;



-- ============================================================================
-- [34/36] egsoft-dashboard-purchases.sql
-- 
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
-- حارس: نسخة واحدة بس من public.push_purchases بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','jsonb','text','boolean','date'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'push_purchases'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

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
-- 3) مجموع اليوم: الـview بيتعمل في الملف اللي بعده
--    (egsoft-dashboard-purchases-drawer.sql) عشان يكون ليه تعريف واحد بس،
--    وفيه عمود المشتريات المدفوعة من الدرج اللي شاشة الملخص بتقراه.
-- ----------------------------------------------------------------------------
commit;

-- ----------------------------------------------------------------------------
-- اللي هيحصل بعد التنفيذ:
--   • التطبيق بيرفع بنود المشتريات بـ push_purchases، ونفس source_id بيتحدّث مكانه.
--   • الموقع بيقرا purchases_daily لليوم اللي مختاره، ولو اليوم مش موجود خالص
--     (اتشال بقاعدة المساحة/الاحتفاظ) بيعرض «البيانات غير متاحة — راجع الجهاز
--     الرئيسي في المحل» بدل ما يعرض صفر.
-- ----------------------------------------------------------------------------



-- ============================================================================
-- [35/36] egsoft-dashboard-purchases-drawer.sql
-- 
-- ============================================================================

-- ============================================================================
-- المشتريات: اللي اتدفع من الدرج
--
-- شاشة الملخص في الموقع بتعرض «صافي الدرج» = المحصل نقدي − المشتريات المدفوعة من الدرج،
-- فالرفع بيقول لكل مشترى هل اتدفع من الدرج ولا لأ. الملف آمن لو اتنفّذ أكتر من مرة.
-- ============================================================================

alter table public.purchases add column if not exists paid_from_drawer boolean not null default true;

-- حارس: نسخة واحدة بس من public.push_purchases بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['uuid','text','jsonb','text','boolean','date'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'push_purchases'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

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



-- ============================================================================
-- [36/36] egsoft-dashboard-purchases-in-dashboard-day.sql
-- 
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

-- حارس: نسخة واحدة بس من public.dashboard_day بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','uuid[]','date'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_day'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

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

-- حارس: نسخة واحدة بس من public.dashboard_days بالمعاملات دي
do $overload_guard$
declare
  v_want text[] := array['text','uuid[]','date'];
  r record;
begin
  for r in
    select p.oid, p.proargtypes::regtype[]::text[] as types
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'dashboard_days'
  loop
    if r.types is distinct from v_want then
      begin
        execute format('drop function %s', r.oid::regprocedure);
      exception when others then null;
      end;
    end if;
  end loop;
end $overload_guard$;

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



-- ============================================================================
-- قفل EXECUTE عن PUBLIC على كل دوال المخطط (المنح الصريح لـ anon وauthenticated زي ما هو)
do $public_lock$
declare
  r record;
begin
  for r in
    select p.oid::regprocedure as sig
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
  loop
    execute format('revoke all on function %s from public', r.sig);
  end loop;
end $public_lock$;


-- ============================================================================
-- قفل الدوال الداخلية على service_role (القائمة نفسها اللي فحص الأمان بيستخدمها)
do $internal_lock$
declare
  r record;
begin
  for r in
    select p.oid::regprocedure as sig
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname = any (array['get_subscription_secret','issue_subscription_code','list_subscription_codes','dashboard_ip_key','dashboard_note_failure','dashboard_clear_failures','dashboard_password_ok','dashboard_session_branch_ids','dashboard_scoped_branch_ids','rate_ok','request_ip','maintenance_report','maintenance_time_column','maintenance_is_protected','enforce_branch_subscription','link_account_to_branch','link_account_to_shop','owner_account_shop_unhide','owner_branch_link_unhide','new_install_code','new_menu_slug','new_table_token','ensure_menu_slug','device_state','assert_branch_device','branch_login_allowed','branch_login_note','resolve_owner_account','shop_main_branch','dashboard_new_token','sync_owner_account_from_branch'])
  loop
    execute format('revoke all on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
  end loop;
end $internal_lock$;


-- ============================================================================
-- سر توقيع أكواد الاشتراك: قيمة عشوائية لكل مشروع، وبتفضل زي ما هي لو الملف اتنفّذ تاني.
insert into public.signing_secrets (name, secret)
values ('subscription_v1', encode(extensions.gen_random_bytes(32), 'hex'))
on conflict (name) do nothing;

-- ============================================================================
-- خلاص. المشروع جاهز.
--
-- اختياري: إدارة المنصة (لو هتستخدم لوحة المنصة وأكواد الاشتراك).
-- شيل علامة -- من السطرين دول وحط إيميلك، وبعدها نفّذهم لوحدهم:
-- insert into public.platform_admins (email, note) values ('you@example.com', 'إدارة المنصة')
--   on conflict (email) do nothing;
--
-- سر توقيع أكواد الاشتراك: الملف عمله بقيمة عشوائية لو مكانش موجود.
-- تقدر تقراها وقت ما تحتاجها بـ: select secret from public.signing_secrets where name = 'subscription_v1';
-- ============================================================================
