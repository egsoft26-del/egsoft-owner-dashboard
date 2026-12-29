-- ============================================================================
-- EG SOFT — خطوة 8 من 29: طاولات الفرع وأكواد QR، app_settings، device_audit
--
-- الملف الأصلي في المستودع: egsoft-dashboard-table-qr.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — أكواد QR للطاولات
-- ملف تكميلي للمشروع اللي اتشغّل عليه egsoft-dashboard-schema.sql قبل كده.
-- آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) جدول dining_tables: كل طاولة في الفرع، ولها توكن واحد بيخصها
--   2) new_table_token / table_url: التوكن والرابط اللي الكود بيوصّل عليه
--   3) assert_branch_device: الجهاز المعتمد للفرع (بيستعمله الرفع كله)
--   4) sync_dining_tables: تطبيق الفرع بيبعت أرقام طاولاته، والدالة بترجّع كل
--      طاولات الفرع بأكوادها
--
-- القاعدة اللي الملف ده موجود عشانها:
--   كود QR بيتطبع على ورق وبيتلزق على الطاولة، فمينفعش يتغيّر أبدًا. التوكن
--   بيتولد مرة واحدة وقت إنشاء صف الطاولة، وبيتخزن في الصف، والدالة ما بتعملش
--   update لأي صف موجود: لو الطاولة موجودة، بتتساب زي ما هي. أي تعديل على
--   الدالة لازم يحافظ على ده، ولو محتاج توقف طاولة استعمل is_active = false
--   وماتمسحش الصف، لأن المسح بيخلي الإنشاء الجاي يطلع توكن جديد.
--
-- اتنقل من المشروع الشغال يوم 2026-12-28. أي تغيير هنا لازم يتنفّذ على المشروع
-- كمان، والعكس.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1) إعدادات الموقع: table_url بيقرا منها عنوان الموقع
-- ----------------------------------------------------------------------------
create table if not exists public.app_settings (
  key        text primary key,
  value      text not null,
  updated_at timestamptz not null default now()
);

-- مطلوب للروابط اللي بتتحط في الأكواد، مثال: https://egsoft.pages.dev
-- لو سبته فاضي، الأكواد هتطلع من غير رابط، والتطبيق هيقول إن مفيش أكواد تتطبع.
insert into public.app_settings (key, value)
values ('public_site_url', '')
on conflict (key) do nothing;

-- ----------------------------------------------------------------------------
-- 2) سجل أجهزة الفرع: أول جهاز بيرفع على الفرع بيتربط بيه
-- ----------------------------------------------------------------------------
create table if not exists public.device_audit (
  id           bigint generated always as identity primary key,
  branch_id    uuid not null references public.branches (id) on delete cascade,
  request_id   uuid,
  action       text not null,
  actor_id     uuid,
  actor_email  text,
  at           timestamptz not null default now(),
  detail       jsonb
);

alter table public.branches add column if not exists approved_machine_id    text;
alter table public.branches add column if not exists approved_machine_label text;
alter table public.branches add column if not exists approved_at            timestamptz;
alter table public.branches add column if not exists handed_over_at         timestamptz;
alter table public.branches add column if not exists handed_over_to_machine_id text;
alter table public.branches add column if not exists handed_over_request_id uuid;

-- ----------------------------------------------------------------------------
-- 3) الطاولات: صف واحد لكل طاولة، والتوكن بيتولد مرة واحدة وبيتخزن
-- ----------------------------------------------------------------------------
create table if not exists public.dining_tables (
  id         uuid primary key default gen_random_uuid(),
  branch_id  uuid not null references public.branches (id) on delete cascade,
  label      text not null,
  qr_token   text not null unique,
  is_active  boolean not null default true,
  created_at timestamptz not null default now(),
  -- رقم الطاولة فريد داخل الفرع: عشان كده نفس الرقم بيرجع لنفس الصف ونفس الكود.
  constraint dining_tables_branch_id_label_key unique (branch_id, label)
);

alter table public.dining_tables enable row level security;
revoke all on public.dining_tables from anon, authenticated;
grant all on public.dining_tables to service_role;

comment on table public.dining_tables is
  'طاولات الفرع وأكوادها. التوكن بيتولد مرة واحدة ومابيتغيّرش: الكود بيتطبع ويلزق على الطاولة.';
comment on column public.dining_tables.qr_token is
  'توكن عشوائي ثابت للطاولة. ممنوع يتجدد أو يتغيّر لأي صف موجود.';

-- ----------------------------------------------------------------------------
-- 4) التوكن والرابط
-- ----------------------------------------------------------------------------
create or replace function public.new_table_token()
 returns text
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_alphabet constant text := 'abcdefghjkmnpqrstuvwxyz23456789';
  v_out      text := '';
  i          integer;
begin
  for i in 1..10 loop
    v_out := v_out || substr(v_alphabet, 1 + floor(random() * length(v_alphabet))::int, 1);
  end loop;
  return v_out;
end;
$function$;

create or replace function public.table_url(p_token text)
 returns text
 language sql
 stable
 security definer
 set search_path to ''
as $function$
  select rtrim((select s.value from public.app_settings s where s.key = 'public_site_url'), '/')
         || '/#/t/' || coalesce(p_token, '')
$function$;

revoke all on function public.new_table_token() from public, anon, authenticated;
revoke all on function public.table_url(text) from public, anon, authenticated;
grant execute on function public.new_table_token() to service_role;
grant execute on function public.table_url(text) to service_role;

-- ----------------------------------------------------------------------------
-- 5) الجهاز المعتمد للفرع
-- ----------------------------------------------------------------------------
create or replace function public.assert_branch_device(p_branch_id uuid, p_machine_id text)
 returns void
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_approved text;
  v_machine  text := trim(coalesce(p_machine_id, ''));
begin
  select b.approved_machine_id into v_approved
  from public.branches b
  where b.id = p_branch_id;

  if exists (select 1 from public.branches b where b.id = p_branch_id and b.handed_over_at is not null) then
    raise exception 'الفرع ده اتسلّم لجهاز تاني ومابقاش بيستقبل رفع.' using errcode = 'DVC01';
  end if;

  -- أول تنصيب: أول جهاز بيرفع على الفرع بيتربط على طول.
  if coalesce(v_approved, '') = '' then
    update public.branches
       set approved_machine_id = v_machine,
           approved_at = now()
     where id = p_branch_id
       and coalesce(approved_machine_id, '') = '';

    insert into public.device_audit (branch_id, action, actor_email, detail)
    values (p_branch_id, 'first_bind', null, jsonb_build_object('machine_id', v_machine));

    return;
  end if;

  if v_approved <> v_machine then
    raise exception 'الجهاز ده مش معتمد للرفع من الفرع ده.' using errcode = 'DVC01';
  end if;
end;
$function$;

revoke all on function public.assert_branch_device(uuid, text) from public, anon, authenticated;
grant execute on function public.assert_branch_device(uuid, text) to service_role;

-- ----------------------------------------------------------------------------
-- 6) الأكواد نفسها
--    التطبيق بيبعت أرقام طاولات الفرع، والدالة بتنشئ الناقص بس وترجّع كل
--    طاولات الفرع بترتيب الأرقام (2 قبل 10). الصفوف الموجودة مابتتلمسش، فالكود
--    اللي اتطبع قبل كده بيفضل زي ما هو.
-- ----------------------------------------------------------------------------
create or replace function public.sync_dining_tables(p_branch_id uuid, p_ingest_key text, p_machine_id text, p_labels text[])
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_branch  public.branches;
  v_label   text;
  v_labels  text[] := '{}';
  v_created integer := 0;
  v_tables  jsonb;
  v_token   text;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  -- الأسماء: trim، بدون فاضي، بدون تكرار، وبحد أقصى 200 ترابيزة
  foreach v_label in array coalesce(p_labels, '{}') loop
    v_label := left(trim(coalesce(v_label, '')), 40);
    continue when v_label = '';
    continue when v_label = any (v_labels);
    v_labels := v_labels || v_label;
    exit when array_length(v_labels, 1) >= 200;
  end loop;

  -- إنشاء الناقص بس
  foreach v_label in array v_labels loop
    if not exists (
      select 1 from public.dining_tables d
      where d.branch_id = v_branch.id and d.label = v_label
    ) then
      loop
        v_token := public.new_table_token();
        exit when not exists (select 1 from public.dining_tables d where d.qr_token = v_token);
      end loop;

      insert into public.dining_tables (branch_id, label, qr_token)
      values (v_branch.id, v_label, v_token)
      on conflict (branch_id, label) do nothing;

      if found then
        v_created := v_created + 1;
      end if;
    end if;
  end loop;

  -- كل ترابيزات الفرع، بترتيب الأرقام لو فيه أرقام (2 قبل 10)
  select coalesce(jsonb_agg(jsonb_build_object(
           'label', t.label,
           'token', t.qr_token,
           'url', public.table_url(t.qr_token),
           'active', t.is_active
         ) order by
           coalesce(nullif(regexp_replace(t.label, '\D', '', 'g'), '')::bigint, 9223372036854775807),
           t.label), '[]'::jsonb)
  into v_tables
  from public.dining_tables t
  where t.branch_id = v_branch.id;

  return jsonb_build_object('ok', true, 'created', v_created, 'tables', v_tables);
end;
$function$;

revoke all on function public.sync_dining_tables(uuid, text, text, text[]) from public;
grant execute on function public.sync_dining_tables(uuid, text, text, text[]) to anon, authenticated, service_role;

comment on function public.sync_dining_tables(uuid, text, text, text[]) is
  'أكواد QR لطاولات الفرع. بتنشئ الناقص بس ومابتغيّرش توكن أي طاولة موجودة: الأكواد بتتطبع وتتلزق على الطاولات.';
