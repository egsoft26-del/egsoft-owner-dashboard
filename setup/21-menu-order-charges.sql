-- ============================================================================
-- EG SOFT — خطوة 21 من 36: خدمة وضريبة طلبات المنيو بنسب كل نوع طلب
--
-- الملف الأصلي في المستودع: egsoft-dashboard-menu-order-charges.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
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
