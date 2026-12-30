-- ============================================================================
-- EG SOFT — خطوة 15 من 36: أجهزة الفرع ونقلها وأكواد التنصيب
--
-- الملف الأصلي في المستودع: egsoft-dashboard-devices.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — أجهزة الفرع ونقلها
-- ملف تكميلي. بيتنفّذ بعد egsoft-dashboard-table-qr.sql (لأنه بيعمل device_audit
-- وأعمدة الجهاز المعتمد) وبعد egsoft-dashboard-subscriptions.sql (لأن أدوات
-- الإدارة بتستخدم is_platform_admin).
-- آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) device_move_requests: طلب نقل الفرع من جهاز لجهاز
--   2) device_state: التطبيق بيسأل: أنا معتمد؟ وفي طلب مستني؟
--   3) request_device_move: التطبيق بيطلب النقل
--   4) list_device_requests وlist_branch_devices وdecide_device_request: إدارة المنصة
--   5) new_install_code وreissue_install_code وlist_branch_install_codes
--
-- القواعد:
--   • نقل الجهاز بيحصل بموافقة إدارة المنصة، ومش من التطبيق لوحده.
--   • القبول بيسلّم الفرع للجهاز الجديد، والجهاز القديم مابقاش يرفع (DVC01).
--   • طلب واحد مستني لكل فرع في نفس الوقت (unique index على الحالة pending).
--   • كود التنصيب بيتحرق بعد الاستخدام، وإعادة الإصدار بتعمل كود جديد.
--
-- اتنقل من المشروع الشغال يوم 2026-12-28. أي تغيير هنا لازم يتنفّذ على المشروع
-- كمان، والعكس.
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- طلبات نقل الجهاز
-- ----------------------------------------------------------------------------
create table if not exists public.device_move_requests (
  id                uuid primary key default gen_random_uuid(),
  branch_id         uuid not null references public.branches (id) on delete cascade,
  from_machine_id   text,
  to_machine_id     text not null,
  to_machine_label  text,
  state             text not null default 'pending'
                      check (state in ('pending', 'approved', 'refused')),
  requested_at      timestamptz not null default now(),
  decided_at        timestamptz,
  decided_by        uuid,
  decided_by_email  text,
  refuse_reason     text,
  decision          text
);
-- طلب واحد مستني لكل فرع في نفس الوقت
create unique index if not exists device_move_one_pending_idx
  on public.device_move_requests (branch_id) where state = 'pending';
create index if not exists device_move_branch_idx
  on public.device_move_requests (branch_id, requested_at desc);

alter table public.device_move_requests enable row level security;
revoke all on public.device_move_requests from anon, authenticated;
grant all on public.device_move_requests to service_role;

-- ----------------------------------------------------------------------------
-- حالة الجهاز المعتمد للفرع، وفي طلب نقل مستني ولا لأ
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.device_state(p_branch_id uuid, p_machine_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch public.branches;
  v_req    public.device_move_requests;
  v_state  text;
begin
  select * into v_branch from public.branches b where b.id = p_branch_id;
  if not found then
    return jsonb_build_object('approved', false, 'state', 'unknown');
  end if;

  if v_branch.handed_over_at is not null then
    return jsonb_build_object(
      'approved', false,
      'state', 'handed_over',
      'start_over', true,
      'machine_id', p_machine_id,
      'handed_over_at', v_branch.handed_over_at,
      'handed_over_to_machine_id', v_branch.handed_over_to_machine_id
    );
  end if;

  if coalesce(v_branch.approved_machine_id, '') = '' then
    return jsonb_build_object(
      'approved', false,
      'state', 'unbound',
      'machine_id', p_machine_id,
      'approved_machine_id', null
    );
  end if;

  if v_branch.approved_machine_id = coalesce(p_machine_id, '') then
    return jsonb_build_object(
      'approved', true,
      'state', 'bound',
      'machine_id', p_machine_id,
      'approved_machine_id', v_branch.approved_machine_id,
      'approved_machine_label', v_branch.approved_machine_label,
      'approved_at', v_branch.approved_at
    );
  end if;

  select * into v_req
  from public.device_move_requests r
  where r.branch_id = p_branch_id
    and r.to_machine_id = coalesce(p_machine_id, '')
  order by r.requested_at desc
  limit 1;

  if not found then
    return jsonb_build_object(
      'approved', false,
      'state', 'moved',
      'machine_id', p_machine_id,
      'approved_machine_id', v_branch.approved_machine_id
    );
  end if;

  v_state := case v_req.state
               when 'pending'  then 'pending'
               when 'approved' then 'moved'
               else 'refused'
             end;

  return jsonb_build_object(
    'approved', false,
    'state', v_state,
    'machine_id', p_machine_id,
    'approved_machine_id', v_branch.approved_machine_id,
    'request_id', v_req.id,
    'requested_at', v_req.requested_at,
    'decided_at', v_req.decided_at,
    'reason', v_req.refuse_reason
  );
end;
$function$;

revoke all on function public.device_state(p_branch_id uuid, p_machine_id text) from public;
grant execute on function public.device_state(p_branch_id uuid, p_machine_id text) to service_role;
-- ----------------------------------------------------------------------------
-- إدارة المنصة: أجهزة الفروع وطلبات النقل
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.list_branch_devices()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_rows jsonb;
begin
  if not public.is_platform_admin() then
    raise exception 'الحساب ده مش أدمن' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(row_to_json(t) order by t.branch_name), '[]'::jsonb)
  into v_rows
  from (
    select b.id as branch_id, b.name as branch_name, b.code as branch_code, s.name as shop_name,
           b.approved_machine_id, b.approved_machine_label, b.approved_at, b.last_seen_at,
           b.handed_over_at, b.handed_over_to_machine_id,
           (select r.state from public.device_move_requests r
             where r.branch_id = b.id order by r.requested_at desc limit 1) as last_request_state
    from public.branches b
    join public.shops s on s.id = b.shop_id
  ) t;

  return v_rows;
end;
$function$;

revoke all on function public.list_branch_devices() from public;
grant execute on function public.list_branch_devices() to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- إدارة المنصة: طلبات نقل الجهاز المستنية
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.list_device_requests(p_limit integer DEFAULT 200)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_rows jsonb;
begin
  if not public.is_platform_admin() then
    raise exception 'الحساب ده مش أدمن' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(row_to_json(t)), '[]'::jsonb)
  into v_rows
  from (
    select r.id,
           r.branch_id,
           b.name  as branch_name,
           b.code  as branch_code,
           s.name  as shop_name,
           r.from_machine_id,
           r.to_machine_id,
           r.to_machine_label,
           r.state,
           r.decision,
           b.handed_over_at,
           b.handed_over_to_machine_id,
           r.requested_at,
           r.decided_at,
           r.decided_by_email,
           r.refuse_reason
    from public.device_move_requests r
    join public.branches b on b.id = r.branch_id
    join public.shops s on s.id = b.shop_id
    order by (r.state = 'pending') desc, r.requested_at desc
    limit greatest(1, least(coalesce(p_limit, 200), 500))
  ) t;

  return v_rows;
end;
$function$;

revoke all on function public.list_device_requests(p_limit integer) from public;
grant execute on function public.list_device_requests(p_limit integer) to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- إدارة المنصة: قبول أو رفض نقل الجهاز، والقبول بيسلّم الفرع للجهاز الجديد
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.decide_device_request(p_request_id uuid, p_decision text, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_req      public.device_move_requests;
  v_decision text := lower(trim(coalesce(p_decision, '')));
  v_reason   text := nullif(left(trim(coalesce(p_reason, '')), 200), '');
  v_email    text := coalesce(auth.jwt() ->> 'email', '');
  v_uid      uuid := auth.uid();
begin
  if not public.is_platform_admin() then
    raise exception 'الحساب ده مش أدمن' using errcode = '42501';
  end if;

  if v_decision not in ('handover', 'replacement', 'refuse') then
    return jsonb_build_object('ok', false, 'error', 'القرار لازم يكون handover أو replacement أو refuse.');
  end if;

  select * into v_req from public.device_move_requests r where r.id = p_request_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'الطلب مش موجود.');
  end if;

  if v_req.state <> 'pending' then
    return jsonb_build_object('ok', false, 'error', 'الطلب ده اتقرر خلاص.', 'state', v_req.state);
  end if;

  -- استبدال جهاز: نفس المحل، الجهاز المعتمد بيتغيّر وبس
  if v_decision = 'replacement' then
    update public.branches
       set approved_machine_id = v_req.to_machine_id,
           approved_machine_label = v_req.to_machine_label,
           approved_at = now()
     where id = v_req.branch_id;

    update public.device_move_requests
       set state = 'approved',
           decision = 'replacement',
           decided_at = now(),
           decided_by = v_uid,
           decided_by_email = v_email
     where id = v_req.id;

    insert into public.device_audit (branch_id, request_id, action, actor_id, actor_email, detail)
    values (v_req.branch_id, v_req.id, 'replacement', v_uid, v_email,
            jsonb_build_object('from_machine_id', v_req.from_machine_id, 'to_machine_id', v_req.to_machine_id));

    return jsonb_build_object('ok', true, 'state', 'bound', 'decision', 'replacement');
  end if;

  -- رفض: كل حاجة زي ما هي
  if v_decision = 'refuse' then
    update public.device_move_requests
       set state = 'refused',
           decision = 'refuse',
           decided_at = now(),
           decided_by = v_uid,
           decided_by_email = v_email,
           refuse_reason = coalesce(v_reason, 'مرفوض')
     where id = v_req.id;

    insert into public.device_audit (branch_id, request_id, action, actor_id, actor_email, detail)
    values (v_req.branch_id, v_req.id, 'refuse', v_uid, v_email,
            jsonb_build_object('to_machine_id', v_req.to_machine_id, 'reason', coalesce(v_reason, 'مرفوض')));

    return jsonb_build_object('ok', true, 'state', 'refused', 'decision', 'refuse');
  end if;

  -- تسليم: الفرع ده بيقف على الجهاز ده، والتطبيق بيبدأ من الأول كمتجر جديد
  update public.branches
     set ingest_key = replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''),
         handed_over_at = now(),
         handed_over_to_machine_id = v_req.to_machine_id,
         handed_over_request_id = v_req.id
   where id = v_req.branch_id;

  update public.menus set is_published = false where branch_id = v_req.branch_id;
  update public.dining_tables set is_active = false where branch_id = v_req.branch_id;
  delete from public.branch_sessions where branch_id = v_req.branch_id;

  update public.table_orders
     set status = 'expired', decided_at = now()
   where branch_id = v_req.branch_id and status = 'pending';

  update public.device_move_requests
     set state = 'approved',
         decision = 'handover',
         decided_at = now(),
         decided_by = v_uid,
         decided_by_email = v_email
   where id = v_req.id;

  insert into public.device_audit (branch_id, request_id, action, actor_id, actor_email, detail)
  values (v_req.branch_id, v_req.id, 'handover', v_uid, v_email,
          jsonb_build_object('from_machine_id', v_req.from_machine_id, 'to_machine_id', v_req.to_machine_id));

  return jsonb_build_object('ok', true, 'state', 'handed_over', 'decision', 'handover');
end;
$function$;

revoke all on function public.decide_device_request(p_request_id uuid, p_decision text, p_reason text) from public;
grant execute on function public.decide_device_request(p_request_id uuid, p_decision text, p_reason text) to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- التطبيق بيطلب نقل الفرع لجهاز تاني
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.request_device_move(p_branch_id uuid, p_ingest_key text, p_machine_id text, p_machine_label text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch  public.branches;
  v_machine text := trim(coalesce(p_machine_id, ''));
  v_label   text := nullif(left(trim(coalesce(p_machine_label, '')), 80), '');
  v_req     public.device_move_requests;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  if length(v_machine) < 8 or length(v_machine) > 128 or v_machine !~ '^[A-Za-z0-9._:-]+$' then
    return jsonb_build_object('ok', false, 'error', 'رقم الجهاز مش مظبوط.');
  end if;

  if v_branch.handed_over_at is not null then
    return jsonb_build_object(
      'ok', false,
      'state', 'handed_over',
      'error', 'الفرع ده اتسلّم خلاص. لازم تبدأ من الأول كمتجر جديد.',
      'handed_over_at', v_branch.handed_over_at
    );
  end if;

  -- أول تنصيب: بنربط الجهاز على طول
  if coalesce(v_branch.approved_machine_id, '') = '' then
    update public.branches
       set approved_machine_id = v_machine,
           approved_machine_label = v_label,
           approved_at = now()
     where id = v_branch.id;

    insert into public.device_audit (branch_id, action, actor_email, detail)
    values (v_branch.id, 'first_bind', null,
            jsonb_build_object('machine_id', v_machine, 'machine_label', v_label));

    return jsonb_build_object('ok', true, 'state', 'bound', 'first_bind', true, 'machine_id', v_machine);
  end if;

  if v_branch.approved_machine_id = v_machine then
    return jsonb_build_object('ok', true, 'state', 'bound', 'first_bind', false, 'machine_id', v_machine);
  end if;

  insert into public.device_move_requests (branch_id, from_machine_id, to_machine_id, to_machine_label)
  values (v_branch.id, v_branch.approved_machine_id, v_machine, v_label)
  on conflict (branch_id) where state = 'pending' do update
    set to_machine_id = excluded.to_machine_id,
        to_machine_label = excluded.to_machine_label,
        from_machine_id = excluded.from_machine_id,
        requested_at = now()
  returning * into v_req;

  return jsonb_build_object(
    'ok', true,
    'state', 'pending',
    'request_id', v_req.id,
    'requested_at', v_req.requested_at,
    'machine_id', v_machine
  );
end;
$function$;

revoke all on function public.request_device_move(p_branch_id uuid, p_ingest_key text, p_machine_id text, p_machine_label text) from public;
grant execute on function public.request_device_move(p_branch_id uuid, p_ingest_key text, p_machine_id text, p_machine_label text) to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- كود تنصيب جديد (حروف وأرقام من غير اللي بتتلخبط)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.new_install_code()
 RETURNS text
 LANGUAGE plpgsql
AS $function$
declare
  alphabet text := '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
  out_code text := '';
  i integer;
begin
  for i in 1..8 loop
    out_code := out_code || substr(alphabet, 1 + floor(random() * length(alphabet))::int, 1);
  end loop;
  return out_code;
end;
$function$;

revoke all on function public.new_install_code() from public;
grant execute on function public.new_install_code() to service_role;
-- ----------------------------------------------------------------------------
-- إصدار كود تنصيب جديد لفرع (بيحرق القديم)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.reissue_install_code(p_branch_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid    uuid := auth.uid();
  v_branch public.branches;
  v_code   text;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;

  select * into v_branch
  from public.branches b
  where b.id = p_branch_id
    and b.id in (select public.current_owner_branch_ids());

  if not found then
    raise exception 'الفرع ده مش بتاعك' using errcode = '42501';
  end if;

  v_code := public.new_install_code();

  update public.branches
     set install_code = v_code,
         install_code_created_at = now(),
         install_code_used_at = null
   where id = v_branch.id;

  return jsonb_build_object('ok', true, 'branch_id', v_branch.id, 'branch_code', v_branch.code, 'install_code', v_code);
end;
$function$;

revoke all on function public.reissue_install_code(p_branch_id uuid) from public;
grant execute on function public.reissue_install_code(p_branch_id uuid) to anon, authenticated, service_role;
-- ----------------------------------------------------------------------------
-- أكواد التنصيب لكل فرع
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.list_branch_install_codes()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid   uuid := auth.uid();
  v_rows  jsonb;
begin
  if v_uid is null then
    raise exception 'لازم تسجل دخول الأول';
  end if;

  select coalesce(jsonb_agg(row_to_json(t) order by t.created_at), '[]'::jsonb)
  into v_rows
  from (
    select b.id, b.name, b.code, b.currency,
           (b.install_code is not null and b.install_code_used_at is null) as install_pending,
           b.install_code_created_at, b.install_code_used_at,
           b.last_seen_at, b.created_at,
           s.require_install_code
    from public.branches b
    join public.shops s on s.id = b.shop_id
    where b.id in (select public.current_owner_branch_ids())
    order by b.created_at
  ) t;

  return v_rows;
end;
$function$;

revoke all on function public.list_branch_install_codes() from public;
grant execute on function public.list_branch_install_codes() to anon, authenticated, service_role;
commit;
