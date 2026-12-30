-- ============================================================================
-- EG SOFT — خطوة 1 من 35: الجداول الأساسية: shops، branches، hourly_summaries، staff، attendance
--
-- الملف الأصلي في المستودع: egsoft-dashboard-schema.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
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
