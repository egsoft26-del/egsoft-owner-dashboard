-- ============================================================================
-- EG SOFT — خطوة 20 من 34: طلبات المنيو (دليفري/تيك أواي) من كود QR
--
-- الملف الأصلي في المستودع: egsoft-dashboard-menu-orders.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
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
