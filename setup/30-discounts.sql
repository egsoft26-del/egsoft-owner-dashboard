-- ============================================================================
-- EG SOFT — خطوة 30 من 35: egsoft-dashboard-discounts.sql
--
-- الملف الأصلي في المستودع: egsoft-dashboard-discounts.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — إجمالي الخصومات
-- ملف تكميلي، آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) عمود discounts_total على hourly_summaries (من غير default: null = مش مبعوت)
--   2) إعادة تعريف ingest_hourly_summary: بتقرا discounts_total من الرفع
--
-- القاعدة اللي الملف ده موجود عشانها:
--   الخصم مش صفر لما الفرع ما يبعتوش. العمود null، واللوحة بتقول
--   «الفرع ما بعتش إجمالي الخصومات» بدل ما تعرض صفر كأنه محسوب.
-- ============================================================================

alter table public.hourly_summaries
  add column if not exists discounts_total numeric(14, 2);

CREATE OR REPLACE FUNCTION public.ingest_hourly_summary(p_branch_id uuid, p_ingest_key text, p_bucket_hour timestamp with time zone, p_payload jsonb, p_machine_id text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_branch          public.branches;
  v_date            date;
  v_payload         jsonb := coalesce(p_payload, '{}'::jsonb);
  v_top_items       jsonb;
  v_expenses        jsonb;
  v_returns         jsonb;
  v_expenses_total  numeric(14, 2);
  v_returns_count   integer;
  v_returns_amount  numeric(14, 2);
  v_discounts_total numeric(14, 2);
  v_id              uuid;
  v_currency        text;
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

  -- لو التطبيق بعت عملة، لازم تكون نفس عملة الفرع
  v_currency := upper(coalesce(v_payload ->> 'currency', ''));
  if v_currency <> '' and v_currency <> v_branch.currency then
    raise exception 'العملة المرسلة (%) مش عملة الفرع (%)', v_currency, v_branch.currency
      using errcode = '22000';
  end if;

  v_top_items := case when jsonb_typeof(v_payload -> 'top_items') = 'array'
                      then v_payload -> 'top_items' else '[]'::jsonb end;
  v_expenses  := case when jsonb_typeof(v_payload -> 'expenses') = 'array'
                      then v_payload -> 'expenses' else '[]'::jsonb end;
  v_returns   := case when jsonb_typeof(v_payload -> 'returns') = 'array'
                      then v_payload -> 'returns' else '[]'::jsonb end;

  v_expenses_total := coalesce(
    nullif(v_payload ->> 'expenses_total', '')::numeric,
    (select coalesce(sum((e ->> 'amount')::numeric), 0) from jsonb_array_elements(v_expenses) e),
    0
  );

  v_returns_count := coalesce(
    nullif(v_payload ->> 'returns_count', '')::integer,
    jsonb_array_length(v_returns)
  );

  v_returns_amount := coalesce(
    nullif(v_payload ->> 'returns_amount', '')::numeric,
    (select coalesce(sum((r ->> 'amount')::numeric), 0) from jsonb_array_elements(v_returns) r),
    0
  );

  -- إجمالي الخصومات: null يعني الفرع ما بعتش الرقم، وده مش صفر
  v_discounts_total := nullif(v_payload ->> 'discounts_total', '')::numeric;

  v_date := coalesce(
    nullif(v_payload ->> 'business_date', '')::date,
    (coalesce(p_bucket_hour, now()) at time zone v_branch.timezone)::date
  );

  insert into public.hourly_summaries as s (
    shop_id, branch_id, bucket_hour, business_date,
    sales_total, orders_count,
    cash_total, card_total, wallet_total,
    cancelled_orders, cancelled_amount, open_tables, running_delivery,
    top_items, expenses, expenses_total, discounts_total,
    returns_count, returns_amount, returns_items,
    collected_total, delivery_commissions_total,
    payload, updated_at
  )
  values (
    v_branch.shop_id, v_branch.id, p_bucket_hour, v_date,
    coalesce(nullif(v_payload ->> 'sales_total', '')::numeric, 0),
    coalesce(nullif(v_payload ->> 'orders_count', '')::integer, 0),
    coalesce(nullif(v_payload #>> '{payments,cash}', '')::numeric, 0),
    coalesce(nullif(v_payload #>> '{payments,card}', '')::numeric, 0),
    coalesce(nullif(v_payload #>> '{payments,wallet}', '')::numeric, 0),
    coalesce(nullif(v_payload ->> 'cancelled_orders', '')::integer, 0),
    coalesce(nullif(v_payload ->> 'cancelled_amount', '')::numeric, 0),
    coalesce(nullif(v_payload ->> 'open_tables', '')::integer, 0),
    coalesce(nullif(v_payload ->> 'running_delivery', '')::integer, 0),
    v_top_items, v_expenses, v_expenses_total, v_discounts_total,
    v_returns_count, v_returns_amount, v_returns,
    coalesce(nullif(v_payload ->> 'collected_total', '')::numeric, 0),
    coalesce(nullif(v_payload ->> 'delivery_commissions_total', '')::numeric, 0),
    -- بدل ما نخزّن نسخة كاملة من الرفع (كانت نص حجم الصف)، بنحفظ حاجة صغيرة للفحص بس
    jsonb_build_object('currency', v_currency, 'business_date', v_date, 'payload_version', 2),
    now()
  )
  on conflict (branch_id, bucket_hour) do update set
    shop_id          = excluded.shop_id,
    business_date    = excluded.business_date,
    sales_total      = excluded.sales_total,
    orders_count     = excluded.orders_count,
    cash_total       = excluded.cash_total,
    card_total       = excluded.card_total,
    wallet_total     = excluded.wallet_total,
    cancelled_orders = excluded.cancelled_orders,
    cancelled_amount = excluded.cancelled_amount,
    open_tables      = excluded.open_tables,
    running_delivery = excluded.running_delivery,
    top_items        = excluded.top_items,
    expenses         = excluded.expenses,
    expenses_total   = excluded.expenses_total,
    discounts_total  = coalesce(excluded.discounts_total, s.discounts_total),
    returns_count    = excluded.returns_count,
    returns_amount   = excluded.returns_amount,
    returns_items    = excluded.returns_items,
    collected_total  = excluded.collected_total,
    delivery_commissions_total = excluded.delivery_commissions_total,
    payload          = excluded.payload,
    updated_at       = now()
  returning s.id into v_id;

  update public.branches
     set last_seen_at = now(),
         owner_username = coalesce(lower(nullif(trim(v_payload->>'owner_username'), '')), owner_username),
         owner_new_account = coalesce((v_payload->>'owner_new_account')::boolean, owner_new_account)
   where id = v_branch.id;

  -- الرفع ده بيقفل أي طلب مزامنة مفتوح للفرع
  update public.sync_requests
     set completed_at = now()
   where branch_id = v_branch.id
     and completed_at is null;

  return jsonb_build_object(
    'ok', true,
    'summary_id', v_id,
    'branch_id', v_branch.id,
    'business_date', v_date,
    'bucket_hour', p_bucket_hour
  );
end;
$function$;

revoke all on function public.ingest_hourly_summary(p_branch_id uuid, p_ingest_key text, p_bucket_hour timestamp with time zone, p_payload jsonb, p_machine_id text) from public;
grant execute on function public.ingest_hourly_summary(p_branch_id uuid, p_ingest_key text, p_bucket_hour timestamp with time zone, p_payload jsonb, p_machine_id text) to anon, authenticated, service_role;
