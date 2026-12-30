-- ============================================================================
-- EG SOFT — خطوة 2 من 35: المتاجر المتعددة وأكوادها
--
-- الملف الأصلي في المستودع: egsoft-dashboard-multitenant.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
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
