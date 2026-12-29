-- ============================================================================
-- EG SOFT — خطوة 26 من 31: روابط المنيو والدليفري وأكواد الطاولات لكل فرع في نداء واحد
--
-- الملف الأصلي في المستودع: egsoft-dashboard-public-links.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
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
