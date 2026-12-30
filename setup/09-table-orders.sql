-- ============================================================================
-- EG SOFT — خطوة 9 من 36: طلبات الطاولات: claim/decide/release
--
-- الملف الأصلي في المستودع: egsoft-dashboard-table-orders.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — طلبات الطاولات من كود QR (ناحية الكاشير)
-- ملف تكميلي للمشروع اللي اتشغّل عليه egsoft-dashboard-table-qr.sql قبل كده.
-- آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) جدول table_orders: الطلب اللي العميل بعته من صفحة طاولته
--   2) claim_next_table_order: التطبيق بيسأل: في طلب مستني؟
--   3) decide_table_order: القبول أو الرفض، ورقم الفاتورة في التطبيق مع القبول
--   4) release_table_order: الطلب يرجع للطابور بدل ما يعلق على جهاز
--   5) عمود branches.table_order_ttl_seconds: مدة صلاحية الطلب
--
-- القواعد اللي الملف ده موجود عشانها:
--   • القرار بيحصل مرة واحدة: الطلب اللي اتقرر مابيتقررش تاني.
--   • القبول من غير رقم أوردر من التطبيق مش قبول، عشان مايبقاش فيه طلب مقبول
--     ومش موجود في الكاشير.
--   • كود رفض الطاولة واحد من خمسة، والجملة اللي العميل بيشوفها مربوطة بالكود.
--   • الطلب المنتهي بيتقفل لوحده، والطلب المقفول مابيتعدلش.
--   • استعمال الطاولة بيوقف بـ is_active = false ومابيمسحش الصف، لأن المسح
--     بيخلي الإنشاء الجاي يطلع توكن جديد والكود الملزوق على الطاولة يبوظ.
--
-- اتنقل من المشروع الشغال يوم 2026-12-28. أي تغيير هنا لازم يتنفّذ على المشروع
-- كمان، والعكس.
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- 1) مدة صلاحية طلب الطاولة (بالثواني)
-- ----------------------------------------------------------------------------
alter table public.branches
  add column if not exists table_order_ttl_seconds integer not null default 300;

-- ----------------------------------------------------------------------------
-- 2) الطلبات
-- ----------------------------------------------------------------------------
create table if not exists public.table_orders (
  id             uuid primary key default gen_random_uuid(),
  branch_id      uuid not null references public.branches (id) on delete cascade,
  table_id       uuid not null references public.dining_tables (id) on delete cascade,
  -- مفتاح بيتولّد للعميل عشان يتابع طلبه من غير ما يشوف طلبات غيره
  client_key     text not null,
  status         text not null default 'pending'
                   check (status in ('pending', 'accepted', 'refused', 'expired')),
  items          jsonb not null,
  lines_count    integer not null,
  units_count    integer not null,
  total          numeric(12, 2) not null,
  currency       text not null,
  note           text,
  app_order_no   text,
  refuse_code    text,
  refuse_reason  text,
  -- بصمة العنوان، مش العنوان نفسه
  ip_hash        text,
  created_at     timestamptz not null default now(),
  expires_at     timestamptz not null,
  claimed_at     timestamptz,
  claimed_by     text,
  decided_at     timestamptz,
  decided_by     text,
  refuse_note    text,
  service_amount numeric(12, 2) not null default 0,
  tax_amount     numeric(12, 2) not null default 0,
  table_open     boolean
);

create index if not exists table_orders_pending_idx
  on public.table_orders (branch_id, created_at) where status = 'pending';
create index if not exists table_orders_table_idx
  on public.table_orders (table_id, created_at desc);

alter table public.table_orders enable row level security;
revoke all on public.table_orders from anon, authenticated;
grant all on public.table_orders to service_role;

comment on table public.table_orders is
  'طلبات الطاولات من كود QR. القرار بيحصل مرة واحدة، والطلب المنتهي بيتقفل لوحده.';

-- ----------------------------------------------------------------------------
-- 3) التطبيق بيسأل عن الطلب المستني
--    الطلبات اللي فات وقتها بتتقفل هنا، والطلب اللي جهاز سابه من غير قرار
--    بيرجع للطابور بعد 90 ثانية.
-- ----------------------------------------------------------------------------
create or replace function public.claim_next_table_order(p_branch_id uuid, p_ingest_key text, p_device_id text default null, p_machine_id text default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_branch  public.branches;
  v_order   public.table_orders;
  v_table   public.dining_tables;
  v_pending integer;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  -- الطلبات اللي فات وقتها بتتقفل لوحدها
  update public.table_orders o
     set status = 'expired', decided_at = now()
   where o.branch_id = v_branch.id
     and o.status = 'pending'
     and o.expires_at < now();

  select * into v_order
  from public.table_orders o
  where o.branch_id = v_branch.id
    and o.status = 'pending'
    and o.expires_at > now()
    and (o.claimed_at is null or o.claimed_at < now() - interval '90 seconds')
  order by o.created_at
  limit 1
  for update skip locked;

  if not found then
    select count(*) into v_pending
    from public.table_orders o
    where o.branch_id = v_branch.id and o.status = 'pending' and o.expires_at > now();

    return jsonb_build_object('ok', true, 'order', null, 'pending_count', coalesce(v_pending, 0));
  end if;

  update public.table_orders
     set claimed_at = now(), claimed_by = nullif(trim(coalesce(p_device_id, '')), '')
   where id = v_order.id;

  select * into v_table from public.dining_tables d where d.id = v_order.table_id;

  select count(*) into v_pending
  from public.table_orders o
  where o.branch_id = v_branch.id and o.status = 'pending' and o.expires_at > now();

  return jsonb_build_object(
    'ok', true,
    'pending_count', coalesce(v_pending, 0),
    'order', jsonb_build_object(
      'id', v_order.id,
      'table_label', v_table.label,
      'items', v_order.items,
      'lines_count', v_order.lines_count,
      'units_count', v_order.units_count,
      'total', v_order.total,
      'service_amount', coalesce(v_order.service_amount, 0),
      'tax_amount', coalesce(v_order.tax_amount, 0),
      'currency', v_order.currency,
      'note', v_order.note,
      'created_at', v_order.created_at,
      'expires_at', v_order.expires_at
    )
  );
end;
$function$;

-- ----------------------------------------------------------------------------
-- 4) القرار
-- ----------------------------------------------------------------------------
create or replace function public.decide_table_order(p_branch_id uuid, p_ingest_key text, p_order_id uuid, p_accept boolean, p_app_order_no text default null, p_refuse_code text default null, p_refuse_reason text default null, p_machine_id text default null, p_table_open boolean default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_branch public.branches;
  v_order  public.table_orders;
  v_code   text := lower(trim(coalesce(p_refuse_code, 'other')));
  v_note   text := nullif(left(trim(coalesce(p_refuse_reason, '')), 200), '');
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  select * into v_order
  from public.table_orders o
  where o.id = p_order_id and o.branch_id = v_branch.id
  for update;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'الطلب مش موجود.');
  end if;

  if v_order.status <> 'pending' then
    return jsonb_build_object('ok', false, 'error', 'الطلب ده اتقرر خلاص.', 'status', v_order.status);
  end if;

  if v_order.expires_at < now() then
    update public.table_orders set status = 'expired', decided_at = now() where id = v_order.id;
    return jsonb_build_object('ok', false, 'error', 'وقت الطلب فات.', 'status', 'expired');
  end if;

  if p_accept then
    -- القبول من غير رقم أوردر من التطبيق مش قبول
    if nullif(trim(coalesce(p_app_order_no, '')), '') is null then
      return jsonb_build_object('ok', false, 'error', 'رقم الأوردر في التطبيق مطلوب مع القبول.');
    end if;

    update public.table_orders
       set status = 'accepted',
           app_order_no = trim(p_app_order_no),
           table_open = coalesce(p_table_open, table_open),
           decided_at = now()
     where id = v_order.id;

    return jsonb_build_object('ok', true, 'status', 'accepted', 'app_order_no', trim(p_app_order_no));
  end if;

  -- الرفض بكود من خمسة بس. النص اللي العميل بيشوفه مكتوب في صفحة الطلب نفسها
  -- ومربوط بالكود، عشان الكلام اللي بيوصله يبقى واحد دايمًا.
  -- سبب الكاشير الحر بيتخزن للمراجعة، ومش بيتبعت للعميل.
  v_code := case v_code
              when 'sold_out'   then 'sold_out'
              when 'table_busy' then 'table_busy'
              when 'closed'     then 'closed'
              when 'duplicate'  then 'duplicate'
              else 'other'
            end;

  update public.table_orders
     set status = 'refused',
         refuse_code = v_code,
         refuse_note = v_note,
         table_open = coalesce(p_table_open, table_open),
         decided_at = now()
   where id = v_order.id;

  return jsonb_build_object('ok', true, 'status', 'refused', 'refuse_code', v_code);
end;
$function$;

-- ----------------------------------------------------------------------------
-- 5) إرجاع الطلب للطابور
-- ----------------------------------------------------------------------------
create or replace function public.release_table_order(p_branch_id uuid, p_ingest_key text, p_order_id uuid, p_machine_id text default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_branch public.branches;
begin
  select * into v_branch
  from public.branches b
  where b.id = p_branch_id and b.ingest_key = p_ingest_key;

  if not found then
    raise exception 'مفتاح الفرع غير صحيح' using errcode = '28000';
  end if;

  perform public.assert_branch_device(v_branch.id, p_machine_id);

  update public.table_orders
     set claimed_at = null, claimed_by = null
   where id = p_order_id and branch_id = v_branch.id and status = 'pending';

  return jsonb_build_object('ok', true);
end;
$function$;

grant execute on function public.claim_next_table_order(uuid, text, text, text) to anon, authenticated, service_role;
grant execute on function public.decide_table_order(uuid, text, uuid, boolean, text, text, text, text, boolean) to anon, authenticated, service_role;
grant execute on function public.release_table_order(uuid, text, uuid, text) to anon, authenticated, service_role;

commit;
