-- ============================================================================
-- EG SOFT — خطوة 29 من 31: درج الكاشير: فتح وقفل لكل يوم، ورفعه من التطبيق
--
-- الملف الأصلي في المستودع: egsoft-dashboard-drawer.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — درج الكاشير
-- ملف تكميلي، آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) جدول drawer_sessions: فتح وقفل الدرج لكل فرع في كل يوم تشغيلي
--   2) ingest_drawer: التطبيق بيرفع فتح الدرج، والمعدود عند القفل
--   3) إعادة تعريف dashboard_ops: بترجّع الدرج مع الحضور
--
-- القاعدة اللي الملف ده موجود عشانها:
--   اللوحة ما تقولش «مفيش درج مفتوح» لما تكون ببساطة ما استلمتش بيانات الدرج.
--   الصف هنا وجوده معناه إن التطبيق بعت. غيابه معناه «مفيش بيانات»، مش «مفيش درج».
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1) صف واحد لكل فرع في كل يوم تشغيلي
-- ----------------------------------------------------------------------------
create table if not exists public.drawer_sessions (
  id                uuid primary key default gen_random_uuid(),
  shop_id           uuid not null references public.shops (id) on delete cascade,
  branch_id         uuid not null references public.branches (id) on delete cascade,
  business_date     date not null,

  opened_at         timestamptz,
  opened_by         text,
  opening_float     numeric(14, 2),

  -- المتوقع في الدرج لحظة القفل: كاش المبيعات + العهدة - المصروفات النقدية
  expected          numeric(14, 2),
  -- اللي الكاشير عده فعليًا
  counted           numeric(14, 2),

  closed_at         timestamptz,
  closed_by         text,
  note              text,

  source_machine_id text,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),

  constraint drawer_sessions_branch_day_unique unique (branch_id, business_date)
);

alter table public.drawer_sessions enable row level security;
revoke all on public.drawer_sessions from public, anon, authenticated;
grant all on public.drawer_sessions to service_role;

comment on table public.drawer_sessions is
  'درج الكاشير: فتح وقفل لكل فرع في اليوم التشغيلي. الصف بيتكتب من تطبيق الفرع بس.';
comment on column public.drawer_sessions.expected is
  'المتوقع في الدرج لحظة القفل. null = التطبيق ما بعتش الرقم ده لسه.';
comment on column public.drawer_sessions.counted is
  'المعدود فعليًا. null = لسه ما اتقفلش.';

create index if not exists drawer_sessions_branch_date_idx
  on public.drawer_sessions (branch_id, business_date desc);

-- ----------------------------------------------------------------------------
-- 2) رفع الدرج من تطبيق الفرع
--    بيتنادى: عند فتح الدرج، وعند القفل، وكل رفعة ساعة (نفس الحالة، upsert).
--    أي حقل مش موجود في p_drawer بيسيب قيمته القديمة زي ما هي.
-- ----------------------------------------------------------------------------
create or replace function public.ingest_drawer(
  p_branch_id      uuid,
  p_ingest_key     text,
  p_business_date  date,
  p_drawer         jsonb,
  p_machine_id     text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_branch public.branches;
  v_date   date;
  v_data   jsonb := coalesce(p_drawer, '{}'::jsonb);
  v_id     uuid;
begin
  if p_branch_id is null or coalesce(p_ingest_key, '') = '' then
    raise exception 'branch_id و ingest_key مطلوبين';
  end if;

  select * into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  v_date := coalesce(p_business_date, (now() at time zone v_branch.timezone)::date);

  insert into public.drawer_sessions as d (
    shop_id, branch_id, business_date,
    opened_at, opened_by, opening_float,
    expected, counted, closed_at, closed_by, note,
    source_machine_id, updated_at
  )
  values (
    v_branch.shop_id, v_branch.id, v_date,
    nullif(v_data ->> 'opened_at', '')::timestamptz,
    nullif(v_data ->> 'opened_by', ''),
    nullif(v_data ->> 'opening_float', '')::numeric,
    nullif(v_data ->> 'expected', '')::numeric,
    nullif(v_data ->> 'counted', '')::numeric,
    nullif(v_data ->> 'closed_at', '')::timestamptz,
    nullif(v_data ->> 'closed_by', ''),
    nullif(v_data ->> 'note', ''),
    nullif(trim(coalesce(p_machine_id, '')), ''),
    now()
  )
  on conflict (branch_id, business_date) do update set
    opened_at         = coalesce(excluded.opened_at, d.opened_at),
    opened_by         = coalesce(excluded.opened_by, d.opened_by),
    opening_float     = coalesce(excluded.opening_float, d.opening_float),
    expected          = coalesce(excluded.expected, d.expected),
    counted           = coalesce(excluded.counted, d.counted),
    closed_at         = coalesce(excluded.closed_at, d.closed_at),
    closed_by         = coalesce(excluded.closed_by, d.closed_by),
    note              = coalesce(excluded.note, d.note),
    source_machine_id = coalesce(excluded.source_machine_id, d.source_machine_id),
    updated_at        = now()
  returning d.id into v_id;

  update public.branches set last_seen_at = now() where id = v_branch.id;

  return jsonb_build_object('ok', true, 'drawer_id', v_id, 'business_date', v_date);
end;
$function$;

revoke all on function public.ingest_drawer(uuid, text, date, jsonb, text) from public;
grant execute on function public.ingest_drawer(uuid, text, date, jsonb, text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 3) dashboard_ops: الحضور والدرج مع بعض
-- ----------------------------------------------------------------------------
create or replace function public.dashboard_ops(
  p_token      text,
  p_branch_ids uuid[],
  p_work_date  date
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ids uuid[] := public.dashboard_scoped_branch_ids(p_token, p_branch_ids);
begin
  return jsonb_build_object(
    'staff', coalesce((
      select jsonb_agg(to_jsonb(s) order by s.name)
      from public.staff s
      where s.branch_id = any(v_ids)
        and s.is_active = true
    ), '[]'::jsonb),
    'attendance', coalesce((
      select jsonb_agg(to_jsonb(a))
      from public.attendance a
      where a.branch_id = any(v_ids)
        and a.work_date = p_work_date
    ), '[]'::jsonb),
    'drawer', coalesce((
      select jsonb_agg(to_jsonb(d))
      from public.drawer_sessions d
      where d.branch_id = any(v_ids)
        and d.business_date = p_work_date
    ), '[]'::jsonb)
  );
end;
$$;

revoke all on function public.dashboard_ops(text, uuid[], date) from public;
grant execute on function public.dashboard_ops(text, uuid[], date) to anon, authenticated, service_role;
