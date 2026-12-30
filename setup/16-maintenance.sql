-- ============================================================================
-- EG SOFT — خطوة 16 من 34: الصيانة: التقرير والتنظيف وتجميع الساعات القديمة
--
-- الملف الأصلي في المستودع: egsoft-dashboard-maintenance.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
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
CREATE OR REPLACE FUNCTION public.maintenance_is_protected(p_table text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select coalesce(p_table ~* '(^|_)(shop|branch|licen[cs]e|licen[cs]ing|owner|account|user|auth|role|permission|menu|product|item|setting|staff|employee|device|subscription|plan|payment_method|invoice|receipt)(s|es)?(_|$)', false)
$function$;

grant execute on function public.maintenance_is_protected(p_table text) to public, anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- العمود الزمني اللي التنظيف بيتحسب عليه
-- ----------------------------------------------------------------------------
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

grant execute on function public.maintenance_time_column(p_table text) to public, anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- حجم البيانات الحية (من غير فراغات)
-- ----------------------------------------------------------------------------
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
