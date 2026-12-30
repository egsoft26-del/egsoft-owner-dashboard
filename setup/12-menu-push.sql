-- ============================================================================
-- EG SOFT — خطوة 12 من 34: نشر المنيو: branches.menu_slug، push_menu، صفحة المنيو العامة
--
-- الملف الأصلي في المستودع: egsoft-dashboard-menu-push.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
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
