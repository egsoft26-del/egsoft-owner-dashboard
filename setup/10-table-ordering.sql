-- ============================================================================
-- EG SOFT — خطوة 10 من 35: منيو الموقع، صفحة الطاولة، إرسال الطلب، إدارة الطاولات
--
-- الملف الأصلي في المستودع: egsoft-dashboard-table-ordering.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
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
