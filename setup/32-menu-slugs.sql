-- ============================================================================
-- EG SOFT — خطوة 32 من 34: عنوان المنيو المقروء، والرابط القديم يفضل شغال
--
-- الملف الأصلي في المستودع: egsoft-dashboard-menu-slugs.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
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
