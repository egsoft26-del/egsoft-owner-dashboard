-- ============================================================================
-- EG SOFT — خطوة 5 من 31: ربط المالك بفروعه
--
-- الملف الأصلي في المستودع: egsoft-dashboard-owner-branches.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — ربط الفروع بحساب المالك + بروفايل المالك
-- ملف تكميلي آمن لو اتنفّذ أكتر من مرة.
--
-- الفكرة اللي اتأكدت:
--   - المالك بيعمل حساب على الموقع (إيميل + كلمة سر)، وبيكمّل اسمه وموبايله وعنوانه.
--   - بيضيف كل فرع لوحده بكود الفرع + كلمة سر الفرع (اللي تطبيق الفرع بيظهرها).
--   - كود المتجر بيفضل كود تنصيب/بيع، مش حاجة المالك بيستخدمها كل يوم.
--
-- اللي بيضيفه:
--   1) branches.owner_id (الفرع مربوط بحساب مالك، فرع فرع)
--   2) current_owner_branch_ids() و RLS بقت على مستوى الفرع
--   3) attach_branch(code, password): يربط الفرع بالحساب بعد التحقق من كلمة السر
--   4) owner_profiles: الاسم والموبايل والعنوان
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1) ملكية الفرع
-- ----------------------------------------------------------------------------
alter table public.branches add column if not exists owner_id uuid references auth.users (id) on delete set null;

create index if not exists branches_owner_idx on public.branches (owner_id);

-- الفروع القديمة اللي كانت بتتبع متجر مملوك تتزرع لصاحبه
update public.branches b
   set owner_id = s.owner_id
  from public.shops s
 where b.shop_id = s.id
   and b.owner_id is null
   and s.owner_id is not null;

-- ----------------------------------------------------------------------------
-- 2) الفروع اللي المالك بيشوفها: اللي مربوطة بحسابه، أو اللي تحت متجره
-- ----------------------------------------------------------------------------
create or replace function public.current_owner_branch_ids()
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  select b.id
  from public.branches b
  where b.owner_id = auth.uid()
     or b.shop_id in (select s.id from public.shops s where s.owner_id = auth.uid())
$$;

drop policy if exists branches_owner_read on public.branches;
create policy branches_owner_read on public.branches
  for select to authenticated
  using (
    owner_id = auth.uid()
    or shop_id in (select public.current_owner_shop_ids())
  );

drop policy if exists summaries_owner_read on public.hourly_summaries;
create policy summaries_owner_read on public.hourly_summaries
  for select to authenticated
  using (branch_id in (select public.current_owner_branch_ids()));

drop policy if exists staff_owner_read on public.staff;
create policy staff_owner_read on public.staff
  for select to authenticated
  using (branch_id in (select public.current_owner_branch_ids()));

drop policy if exists attendance_owner_read on public.attendance;
create policy attendance_owner_read on public.attendance
  for select to authenticated
  using (branch_id in (select public.current_owner_branch_ids()));

drop policy if exists sync_requests_owner_read on public.sync_requests;
create policy sync_requests_owner_read on public.sync_requests
  for select to authenticated
  using (branch_id in (select public.current_owner_branch_ids()));

-- ----------------------------------------------------------------------------
-- 3) ربط فرع بحساب المالك بكود الفرع + كلمة سر الفرع
-- ----------------------------------------------------------------------------
create or replace function public.attach_branch(
  p_code     text,
  p_password text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_branch public.branches;
  v_shop   public.shops;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;

  if coalesce(trim(p_code), '') = '' or coalesce(p_password, '') = '' then
    return jsonb_build_object('ok', false, 'error', 'اكتب كود الفرع وكلمة السر');
  end if;

  select * into v_branch
  from public.branches b
  where upper(coalesce(b.code, '')) = upper(trim(p_code))
  limit 1;

  if not found or v_branch.login_password_hash is null then
    return jsonb_build_object('ok', false, 'error', 'كود الفرع أو كلمة السر غلط');
  end if;

  if v_branch.login_locked_until is not null and v_branch.login_locked_until > now() then
    return jsonb_build_object(
      'ok', false,
      'error', 'محاولات كتير غلط على الفرع ده. جرّب تاني بعد ربع ساعة.'
    );
  end if;

  if extensions.crypt(p_password, v_branch.login_password_hash) <> v_branch.login_password_hash then
    update public.branches
       set login_failed_count = case
             when login_failed_count + 1 >= 5 then 0
             else login_failed_count + 1
           end,
           login_locked_until = case
             when login_failed_count + 1 >= 5 then now() + interval '15 minutes'
             else login_locked_until
           end
     where id = v_branch.id;

    return jsonb_build_object('ok', false, 'error', 'كود الفرع أو كلمة السر غلط');
  end if;

  if v_branch.owner_id is not null and v_branch.owner_id <> v_uid then
    return jsonb_build_object(
      'ok', false,
      'error', 'الفرع ده مربوط بحساب تاني. لو الفرع بتاعك، غيّر كلمة سر الفرع من تطبيق الفرع وبعدها اربطه تاني.'
    );
  end if;

  update public.branches
     set owner_id = v_uid,
         login_failed_count = 0,
         login_locked_until = null
   where id = v_branch.id
   returning * into v_branch;

  select * into v_shop from public.shops s where s.id = v_branch.shop_id;

  return jsonb_build_object(
    'ok', true,
    'branch', jsonb_build_object(
      'id', v_branch.id,
      'name', v_branch.name,
      'code', v_branch.code,
      'currency', v_branch.currency,
      'timezone', v_branch.timezone,
      'shop_name', v_shop.name
    )
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 4) بروفايل المالك
-- ----------------------------------------------------------------------------
create table if not exists public.owner_profiles (
  user_id     uuid primary key references auth.users (id) on delete cascade,
  full_name   text,
  mobile      text,
  address     text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

alter table public.owner_profiles enable row level security;

drop policy if exists owner_profiles_self_read on public.owner_profiles;
create policy owner_profiles_self_read on public.owner_profiles
  for select to authenticated
  using (user_id = auth.uid());

drop policy if exists owner_profiles_self_insert on public.owner_profiles;
create policy owner_profiles_self_insert on public.owner_profiles
  for insert to authenticated
  with check (user_id = auth.uid());

drop policy if exists owner_profiles_self_update on public.owner_profiles;
create policy owner_profiles_self_update on public.owner_profiles
  for update to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

grant select, insert, update on public.owner_profiles to authenticated;
revoke all on public.owner_profiles from anon;

-- ----------------------------------------------------------------------------
-- 5) الصلاحيات
-- ----------------------------------------------------------------------------
revoke all on function public.current_owner_branch_ids() from public;
revoke all on function public.current_owner_branch_ids() from anon;
grant execute on function public.current_owner_branch_ids() to authenticated;

revoke all on function public.attach_branch(text, text) from public;
revoke all on function public.attach_branch(text, text) from anon;
grant execute on function public.attach_branch(text, text) to authenticated;

-- ----------------------------------------------------------------------------
-- 6) تحقق
-- ----------------------------------------------------------------------------
do $$
declare
  v_col integer;
  v_tbl integer;
begin
  select count(*) into v_col
  from information_schema.columns
  where table_schema = 'public' and table_name = 'branches' and column_name = 'owner_id';

  select count(*) into v_tbl
  from information_schema.tables
  where table_schema = 'public' and table_name = 'owner_profiles';

  raise notice 'branches.owner_id: %', case when v_col = 1 then 'موجود' else 'ناقص' end;
  raise notice 'owner_profiles: %', case when v_tbl = 1 then 'جاهز' else 'ناقص' end;
end;
$$;
