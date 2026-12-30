-- ============================================================================
-- EG SOFT — خطوة 24 من 35: إزالة فرع من حساب المالك
--
-- الملف الأصلي في المستودع: egsoft-dashboard-branch-remove.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — إزالة فرع من حساب المالك
-- ملف تكميلي. بيتنفّذ بعد egsoft-dashboard-owner-signup.sql (وبعده
-- egsoft-dashboard-devices.sql اللي بيقفل الفروع اللي اتسلّمت لجهاز تاني).
-- آمن لو اتنفّذ أكتر من مرة.
--
-- الفكرة:
--   المالك بيعمل حساب على الموقع، وبيضيف فروعه بكود المطعم وكود الفرع. بعدين
--   بيلاقي فرع جوه حسابه جهازُه مش موجود خلاص (اتطبق مسح/إعادة تسطيب، أو كود
--   ضاع)، وعايز يشيله من حسابه من غير ما يبعت حد يعمل حاجة.
--
--   الفرع بيظهر على الحساب بتلات طرق (شوف dashboard_session_branch_ids):
--     1) الفرع تحت مطعم الحساب (owner_accounts.shop_id)
--     2) الفرع متسجل بنفس اسم المستخدم (branches.owner_username)
--     3) الفرع مربوط بالحساب بكود (owner_branch_links)
--   عشان كده «الإزالة» مش مسح لصف الفرع: المسح بيمسح مبيعات ومطبخ وشكاوى
--   وموظفين، وبيمنع صاحب الفرع من إنه يرجّعه بكوده. الإزالة هنا سطر في
--   owner_branch_hidden، ودوال الجلسة بتستبعده — فالفرع يختفي من الحساب في
--   كل الشاشات، والبيانات تفضل مكانها، ويرجع بكود المطعم وكود الفرع زي الأول.
--
--   الفرع الميت (اللي بطل يرفع) بيتشال من القاعدة كلها لوحده بعد 60 يوم
--   بـ purge_idle_branches، فالفرع المخفي مش بيفضل قاعد للأبد.
--
-- اللي بيضيفه:
--   1) جدول owner_branch_hidden
--   2) dashboard_session_branch_ids بقت بتستبعد الفروع المخفية
--   3) إضافة الفرع بكوده (أو إضافة مطعمه) بترجّعه تاني: بتمسح سطر الإخفاء
--   4) dashboard_remove_branch(token, branch_id): إزالة فرع من الحساب
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- 1) الفروع المخفية عن حساب المالك
--    مفيش مسح لأي بيانات فرع هنا: سطر واحد لكل (حساب، فرع).
-- ----------------------------------------------------------------------------
create table if not exists public.owner_branch_hidden (
  owner_account_id uuid not null references public.owner_accounts (id) on delete cascade,
  branch_id        uuid not null references public.branches (id) on delete cascade,
  hidden_at        timestamptz not null default now(),
  primary key (owner_account_id, branch_id)
);

comment on table public.owner_branch_hidden is
  'فرع شاله المالك من حسابه على الموقع. الفرع وبياناته بيفضلوا في القاعدة، وبيختفوا من الحساب بس، وبيرجعوا بكود المطعم/كود الفرع.';

alter table public.owner_branch_hidden enable row level security;
-- مفيش أي policy: الجدول بيتقرا ويتكتب من الدوال بس.
revoke all on public.owner_branch_hidden from anon, authenticated;

create index if not exists owner_branch_hidden_branch_idx
  on public.owner_branch_hidden (branch_id);

-- ----------------------------------------------------------------------------
-- 2) الفروع اللي الجلسة بتفتحها
--    نفس النسخة اللي في owner-signup، وبسطر واحد جديد: الفروع المخفية مش
--    داخلة. كل دوال الموقع بتمر من هنا (dashboard_branches وdashboard_days
--    وdashboard_ops...)، فالفرع المخفي بيختفي من كل الشاشات مرة واحدة.
-- ----------------------------------------------------------------------------
create or replace function public.dashboard_session_branch_ids(p_token text)
returns uuid[]
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.dashboard_sessions;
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

  update public.dashboard_sessions set last_used_at = now() where id = v_session.id;

  if v_session.kind = 'branch' then
    return array[v_session.branch_id];
  end if;

  return (
    select coalesce(array_agg(b.id order by b.created_at), '{}'::uuid[])
    from public.branches b
    join public.owner_accounts a on a.id = v_session.owner_account_id
    where (b.shop_id = a.shop_id
       or lower(btrim(coalesce(b.owner_username, ''))) = a.username_key
       or exists (
         select 1 from public.owner_branch_links l
         where l.owner_account_id = a.id and l.branch_id = b.id
       ))
      and not exists (
        select 1 from public.owner_branch_hidden h
        where h.owner_account_id = a.id and h.branch_id = b.id
      )
  );
end;
$$;

revoke all on function public.dashboard_session_branch_ids(text) from public;

-- ----------------------------------------------------------------------------
-- 3) الرجوع: الفرع اللي بيتضاف بكوده بيرجع للحساب على طول
--    (أي إضافة لكود فرع بتكتب سطر في owner_branch_links)
-- ----------------------------------------------------------------------------
create or replace function public.owner_branch_link_unhide()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.owner_branch_hidden h
   where h.owner_account_id = new.owner_account_id
     and h.branch_id = new.branch_id;
  return new;
end;
$$;

revoke all on function public.owner_branch_link_unhide() from public;

drop trigger if exists owner_branch_links_unhide on public.owner_branch_links;
create trigger owner_branch_links_unhide
  after insert on public.owner_branch_links
  for each row execute function public.owner_branch_link_unhide();

-- ونفس الحاجة لو رجّع المطعم كله بكود المطعم: كل فروع المطعم بترجع، والمخفي
-- منها معاهم — لأن كود المطعم معناه «افتحلي كل حاجة تحت المطعم ده».
create or replace function public.owner_account_shop_unhide()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.shop_id is not null and new.shop_id is distinct from old.shop_id then
    delete from public.owner_branch_hidden h
     using public.branches b
     where h.branch_id = b.id
       and h.owner_account_id = new.id
       and b.shop_id = new.shop_id;
  end if;
  return new;
end;
$$;

revoke all on function public.owner_account_shop_unhide() from public;

drop trigger if exists owner_accounts_shop_unhide on public.owner_accounts;
create trigger owner_accounts_shop_unhide
  after update of shop_id on public.owner_accounts
  for each row execute function public.owner_account_shop_unhide();

-- ----------------------------------------------------------------------------
-- 4) إزالة فرع من حساب المالك
--    p_branch_id لازم يكون فرع ظاهر على الحساب دلوقتي، وإلا مفيش حاجة تتشال.
--    الرد بيقول هل الجهاز لسه بيرفع (آخر رفع أقل من ساعتين) عشان الشاشة
--    تكتب للمالك الحقيقة: جهاز شغال ولا جهاز مش موجود.
-- ----------------------------------------------------------------------------
create or replace function public.dashboard_remove_branch(
  p_token     text,
  p_branch_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.dashboard_sessions;
  v_account public.owner_accounts;
  v_branch  public.branches;
  v_live    boolean;
  v_left    integer;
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

  if p_branch_id is null then
    return jsonb_build_object('ok', false, 'error', 'اختار الفرع اللي عايز تشيله.');
  end if;

  select * into v_account from public.owner_accounts a where a.id = v_session.owner_account_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'الحساب مش موجود.');
  end if;

  select * into v_branch from public.branches b where b.id = p_branch_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'الفرع ده مش موجود خلاص، حدّث الصفحة.');
  end if;

  -- الفرع لازم يكون ظاهر على الحساب دلوقتي: مفيش حساب يشيل فرع مش بتاعه.
  if not (p_branch_id = any (public.dashboard_session_branch_ids(p_token))) then
    return jsonb_build_object('ok', false, 'error', 'الفرع ده مش على حسابك.');
  end if;

  v_live := v_branch.last_seen_at is not null
            and v_branch.last_seen_at > now() - interval '2 hours';

  insert into public.owner_branch_hidden (owner_account_id, branch_id)
  values (v_account.id, v_branch.id)
  on conflict (owner_account_id, branch_id) do update set hidden_at = now();

  -- الربط بكود الفرع بيتشال مع الإزالة، عشان الإضافة بكوده ترجّعه من غير ما
  -- يفضل سطر قديم معلّق.
  delete from public.owner_branch_links l
   where l.owner_account_id = v_account.id
     and l.branch_id = v_branch.id;

  select cardinality(public.dashboard_session_branch_ids(p_token)) into v_left;

  return jsonb_build_object(
    'ok', true,
    'branch_id', v_branch.id,
    'branch_name', v_branch.name,
    'branch_code', v_branch.code,
    'last_seen_at', v_branch.last_seen_at,
    'device_live', v_live,
    'branches', coalesce(v_left, 0)
  );
end;
$$;

revoke all on function public.dashboard_remove_branch(text, uuid) from public;
grant execute on function public.dashboard_remove_branch(text, uuid) to anon, authenticated;

commit;

-- ----------------------------------------------------------------------------
-- 5) تحقق سريع (بيطبع نتيجة، مش بيغيّر حاجة)
-- ----------------------------------------------------------------------------
do $$
declare
  v_table integer;
  v_funcs integer;
begin
  select count(*) into v_table
  from information_schema.tables
  where table_schema = 'public' and table_name = 'owner_branch_hidden';

  select count(*) into v_funcs
  from information_schema.routines
  where routine_schema = 'public'
    and routine_name in ('dashboard_remove_branch', 'owner_branch_link_unhide', 'owner_account_shop_unhide');

  raise notice 'جدول الفروع المخفية: % من 1', v_table;
  raise notice 'دوال الإزالة: % من 3', v_funcs;
end;
$$;
