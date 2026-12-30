-- ============================================================================
-- EG SOFT — خطوة 11 من 35: تعليق على كل سطر، والخدمة والضريبة، وعلامة الطاولة المشغولة
--
-- الملف الأصلي في المستودع: egsoft-dashboard-table-order-comments-charges.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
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
