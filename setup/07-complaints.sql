-- ============================================================================
-- EG SOFT — خطوة 7 من 29: شكاوى العملاء من كود الفاتورة
--
-- الملف الأصلي في المستودع: egsoft-dashboard-complaints.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — شكاوى العملاء
-- Supabase → SQL Editor → New query → الصق الملف كله → Run
--
-- الملف آمن لو اتنفّذ أكتر من مرة: if not exists / create or replace /
-- drop policy if exists.
--
-- اللي بيعمله بالترتيب:
--   1) عمود branches.complaint_token: التوكن اللي بيتبني عليه رابط صفحة الشكوى
--   2) جدول public.complaints + RLS (المالك بيقرا شكاوى فروعه وبس)
--   3) branch_complaint_link(): تطبيق الفرع بيسأل عن رابطه (بمفتاح الفرع)
--   4) public_complaint_shop() و submit_complaint(): صفحة الشكوى العامة
--   5) branch_complaints() و branch_complaint_read(): صندوق الشكاوى في تطبيق الفرع
--   6) owner_complaints() و owner_complaint_read(): صندوق الشكاوى في لوحة المالك
--
-- الاعتماد: public.current_owner_branch_ids() من egsoft-dashboard-owner-branches.sql
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 0) عنوان الموقع العام: المكان الوحيد اللي بيتغيّر لو الدومين اتغيّر
-- ----------------------------------------------------------------------------
create or replace function public.public_site_base()
returns text
language sql
immutable
set search_path = ''
as $$
  select 'https://egsoft.pages.dev'::text
$$;

grant execute on function public.public_site_base() to anon, authenticated;

-- ----------------------------------------------------------------------------
-- 1) توكن الشكوى لكل فرع
--    التوكن عشوائي مش مبني على كود الفرع، فمحدش يقدر يخمّن رابط فرع تاني.
-- ----------------------------------------------------------------------------
alter table public.branches add column if not exists complaint_token text;

create unique index if not exists branches_complaint_token_idx
  on public.branches (complaint_token)
  where complaint_token is not null;

-- ----------------------------------------------------------------------------
-- 2) جدول الشكاوى
--    rating 1..5 أو null، و reason كود من قايمة ثابتة، و body نص حر، و phone اختياري.
--    read_at فاضي = الشكوى لسه ما اتقريتش. ده اللي بيفرّق المقروء عن غير المقروء
--    في اللوحة وفي التطبيق، وهو مخزّن في القاعدة عشان الحالتين يتفقوا.
-- ----------------------------------------------------------------------------
create table if not exists public.complaints (
  id          uuid primary key default gen_random_uuid(),
  shop_id     uuid not null references public.shops (id) on delete cascade,
  branch_id   uuid not null references public.branches (id) on delete cascade,
  rating      smallint,
  reason      text,
  body        text,
  phone       text,
  created_at  timestamptz not null default now(),
  read_at     timestamptz,
  constraint complaints_rating_range check (rating is null or (rating >= 1 and rating <= 5)),
  constraint complaints_reason_known check (
    reason is null or reason in ('food', 'service', 'wait', 'clean', 'price', 'other')
  )
);

create index if not exists complaints_branch_created_idx
  on public.complaints (branch_id, created_at desc);

create index if not exists complaints_unread_idx
  on public.complaints (branch_id)
  where read_at is null;

alter table public.complaints enable row level security;

-- المالك بيقرا شكاوى فروعه بس. مفيش أي سياسة كتابة:
-- الإدخال والتحديث بيحصلوا من الدوال تحت وبس.
drop policy if exists complaints_owner_read on public.complaints;
create policy complaints_owner_read on public.complaints
  for select to authenticated
  using (branch_id in (select public.current_owner_branch_ids()));

grant select on public.complaints to authenticated;

-- ----------------------------------------------------------------------------
-- 3) رابط الشكوى للفرع: تطبيق الفرع بيسأل بمفتاح الفرع، واللوحة بتولّد التوكن
--    أول مرة وبعدها بترجع نفس الرابط.
-- ----------------------------------------------------------------------------
create or replace function public.branch_complaint_link(
  p_branch_id   uuid,
  p_ingest_key  text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch public.branches;
  v_token  text;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  v_token := coalesce(v_branch.complaint_token, '');

  if v_token = '' then
    -- 12 حرف عشوائي؛ بنعيد المحاولة لو صادف توكن موجود (احتمال بعيد جدًا).
    for attempt in 1..5 loop
      v_token := substr(replace(gen_random_uuid()::text, '-', ''), 1, 12);
      begin
        update public.branches b
           set complaint_token = v_token
         where b.id = v_branch.id
           and b.complaint_token is null;
        exit;
      exception when unique_violation then
        v_token := '';
      end;
    end loop;

    select coalesce(b.complaint_token, '') into v_token
    from public.branches b
    where b.id = v_branch.id;
  end if;

  if v_token = '' then
    return jsonb_build_object('ok', false, 'error', 'تعذر تجهيز رابط الشكوى. جرّب تاني.');
  end if;

  return jsonb_build_object(
    'ok', true,
    'token', v_token,
    'url', public.public_site_base() || '/#/c/' || v_token
  );
end;
$$;

grant execute on function public.branch_complaint_link(uuid, text) to anon, authenticated;

-- ----------------------------------------------------------------------------
-- 4) الصفحة العامة: اسم المكان اللي بيستقبل الزائر، وكام سؤال بس
-- ----------------------------------------------------------------------------
create or replace function public.public_complaint_shop(p_token text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_branch public.branches;
  v_shop   public.shops;
begin
  select * into v_branch
  from public.branches b
  where b.complaint_token = nullif(trim(p_token), '');

  if not found then
    return jsonb_build_object('ok', false, 'error', 'الرابط مش مظبوط.');
  end if;

  select * into v_shop from public.shops s where s.id = v_branch.shop_id;

  return jsonb_build_object(
    'ok', true,
    'shop_name', coalesce(nullif(v_shop.name, ''), 'المكان'),
    'branch_name', coalesce(nullif(v_branch.name, ''), '')
  );
end;
$$;

grant execute on function public.public_complaint_shop(text) to anon, authenticated;

-- ----------------------------------------------------------------------------
-- 5) إرسال الشكوى من الزائر
--    - لازم حاجة واحدة على الأقل: تقييم أو سبب أو كلام.
--    - نفس الكلام من نفس الرقم خلال دقيقتين بيتحسب تكرار، مش شكوى جديدة.
--    - أكتر من 10 شكاوى لنفس الفرع في 10 دقايق بيترفض (حماية من العبث بالكود).
-- ----------------------------------------------------------------------------
create or replace function public.submit_complaint(
  p_token   text,
  p_rating  integer default null,
  p_reason  text default null,
  p_body    text default null,
  p_phone   text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch   public.branches;
  v_rating   smallint;
  v_reason   text := nullif(trim(coalesce(p_reason, '')), '');
  v_body     text := nullif(trim(coalesce(p_body, '')), '');
  v_phone    text := nullif(trim(coalesce(p_phone, '')), '');
  v_recent   integer;
  v_duplicate uuid;
  v_new      public.complaints;
begin
  select * into v_branch
  from public.branches b
  where b.complaint_token = nullif(trim(p_token), '');

  if not found then
    return jsonb_build_object('ok', false, 'error', 'الرابط مش مظبوط.');
  end if;

  if p_rating is null then
    v_rating := null;
  elsif p_rating between 1 and 5 then
    v_rating := p_rating::smallint;
  else
    return jsonb_build_object('ok', false, 'error', 'التقييم لازم من 1 لـ 5.');
  end if;

  if v_reason is not null and v_reason not in ('food', 'service', 'wait', 'clean', 'price', 'other') then
    return jsonb_build_object('ok', false, 'error', 'السبب مش معروف.');
  end if;

  if v_body is not null and char_length(v_body) > 1000 then
    v_body := left(v_body, 1000);
  end if;

  if v_phone is not null and char_length(v_phone) > 20 then
    v_phone := left(v_phone, 20);
  end if;

  if v_rating is null and v_reason is null and v_body is null then
    return jsonb_build_object('ok', false, 'error', 'اكتب لنا حاجة صغيرة الأول.');
  end if;

  select count(*) into v_recent
  from public.complaints c
  where c.branch_id = v_branch.id
    and c.created_at > now() - interval '10 minutes';

  if v_recent >= 10 then
    return jsonb_build_object('ok', false, 'error', 'وصلتنا شكاوى كتير دلوقتي. جرّب بعد شوية.');
  end if;

  select c.id into v_duplicate
  from public.complaints c
  where c.branch_id = v_branch.id
    and coalesce(c.rating, 0) = coalesce(v_rating, 0)
    and coalesce(c.reason, '') = coalesce(v_reason, '')
    and coalesce(c.body, '') = coalesce(v_body, '')
    and coalesce(c.phone, '') = coalesce(v_phone, '')
    and c.created_at > now() - interval '2 minutes'
  order by c.created_at desc
  limit 1;

  if found then
    return jsonb_build_object('ok', true, 'duplicate', true, 'id', v_duplicate);
  end if;

  insert into public.complaints (shop_id, branch_id, rating, reason, body, phone)
  values (v_branch.shop_id, v_branch.id, v_rating, v_reason, v_body, v_phone)
  returning * into v_new;

  return jsonb_build_object('ok', true, 'duplicate', false, 'id', v_new.id, 'created_at', v_new.created_at);
end;
$$;

grant execute on function public.submit_complaint(text, integer, text, text, text) to anon, authenticated;

-- ----------------------------------------------------------------------------
-- 6) صندوق الشكاوى في تطبيق الفرع (بيتفتح بمفتاح الفرع زي باقي نداءات الرفع)
-- ----------------------------------------------------------------------------
create or replace function public.branch_complaints(
  p_branch_id   uuid,
  p_ingest_key  text,
  p_limit       integer default 60
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch public.branches;
  v_limit  integer := least(greatest(coalesce(p_limit, 60), 1), 200);
  v_unread integer;
  v_rows   jsonb;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  select count(*) into v_unread
  from public.complaints c
  where c.branch_id = v_branch.id
    and c.read_at is null;

  select coalesce(jsonb_agg(to_jsonb(t) order by t.created_at desc), '[]'::jsonb) into v_rows
  from (
    select c.id, c.rating, c.reason, c.body, c.phone, c.created_at, c.read_at
    from public.complaints c
    where c.branch_id = v_branch.id
    order by c.created_at desc
    limit v_limit
  ) t;

  return jsonb_build_object('ok', true, 'unread', v_unread, 'rows', v_rows);
end;
$$;

grant execute on function public.branch_complaints(uuid, text, integer) to anon, authenticated;

create or replace function public.branch_complaint_read(
  p_branch_id      uuid,
  p_ingest_key     text,
  p_complaint_id   uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch public.branches;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  update public.complaints c
     set read_at = coalesce(c.read_at, now())
   where c.id = p_complaint_id
     and c.branch_id = v_branch.id;

  return jsonb_build_object('ok', found);
end;
$$;

grant execute on function public.branch_complaint_read(uuid, text, uuid) to anon, authenticated;

-- ----------------------------------------------------------------------------
-- 7) صندوق الشكاوى في لوحة المالك (حساب المالك، كل فروعه)
-- ----------------------------------------------------------------------------
create or replace function public.owner_complaints(p_limit integer default 100)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_limit  integer := least(greatest(coalesce(p_limit, 100), 1), 300);
  v_unread integer;
  v_rows   jsonb;
begin
  if auth.uid() is null then
    return jsonb_build_object('ok', false, 'error', 'لازم تسجل دخول الأول.');
  end if;

  select count(*) into v_unread
  from public.complaints c
  where c.branch_id in (select public.current_owner_branch_ids())
    and c.read_at is null;

  select coalesce(jsonb_agg(to_jsonb(t) order by t.created_at desc), '[]'::jsonb) into v_rows
  from (
    select c.id, c.branch_id, coalesce(b.name, '') as branch_name, c.rating, c.reason,
           c.body, c.phone, c.created_at, c.read_at
    from public.complaints c
    join public.branches b on b.id = c.branch_id
    where c.branch_id in (select public.current_owner_branch_ids())
    order by c.created_at desc
    limit v_limit
  ) t;

  return jsonb_build_object('ok', true, 'unread', v_unread, 'rows', v_rows);
end;
$$;

grant execute on function public.owner_complaints(integer) to authenticated;

create or replace function public.owner_complaint_read(p_complaint_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'لازم تسجل دخول الأول.');
  end if;

  update public.complaints c
     set read_at = coalesce(c.read_at, now())
   where c.id = p_complaint_id
     and c.branch_id in (select public.current_owner_branch_ids());

  return jsonb_build_object('ok', found);
end;
$$;

grant execute on function public.owner_complaint_read(uuid) to authenticated;
