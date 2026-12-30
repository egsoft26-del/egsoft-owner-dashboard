-- ============================================================================
-- EG SOFT — خطوة 33 من 34: إشعار المطبخ بالطلب الجديد فورًا (pg_net)
--
-- الملف الأصلي في المستودع: egsoft-dashboard-order-push.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- 27) إشعار للعميل لما طلب الترابيزة يتأكد أو ما يوصلش
--
-- الفكرة: العميل بيسجل اشتراك Web Push بعد ما يبعت الطلب (بمفتاحه هو، مش
-- بحساب). وظيفة كل دقيقة بتشوف الطلبات اللي اتقرر عليها واشتراكها لسه ما اتبعتش،
-- وبتنده دالة الموقع (Pages Function) اللي بتوقّع وتبعت الإشعار بنفسها.
--
-- كل ده على الخطة المجانية: pg_cron + pg_net موجودين في Supabase، والإرسال
-- من Pages Function (مجاني)، ومفيش أي خدمة Push مدفوعة.
--
-- آمن التكرار.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 0) pg_net: عشان الداتابيز تقدر تنده دالة الموقع
-- ----------------------------------------------------------------------------
-- على Supabase الامتداد متاح. لو القاعدة مش عليها الامتداد (نسخة محلية مثلًا) بنكمّل
-- من غيره: الجدول والدوال بتتعمل عادي، والإرسال بيرجع خطأ محفوظ بدل ما يوقف الطلب.
do $$
begin
  begin
    create extension if not exists pg_net;
  exception when others then
    raise notice 'pg_net مش متاح على القاعدة دي: إشعارات Push هتشتغل لما الامتداد يتفعّل.';
  end;
end $$;

-- سر بين الداتابيز ودالة الموقع، بيتولد مرة واحدة ويفضل
insert into public.app_settings (key, value)
values ('push_secret', encode(extensions.gen_random_bytes(24), 'hex'))
on conflict (key) do nothing;

-- ----------------------------------------------------------------------------
-- 1) اشتراكات الإشعار
-- ----------------------------------------------------------------------------
create table if not exists public.order_push_subscriptions (
  id          uuid primary key default gen_random_uuid(),
  order_id    uuid not null references public.table_orders (id) on delete cascade,
  endpoint    text not null,
  p256dh      text not null,
  auth        text not null,
  created_at  timestamptz not null default now(),
  sent_at     timestamptz,
  attempts    integer not null default 0,
  unique (order_id)
);

alter table public.order_push_subscriptions enable row level security;

-- مفيش سياسات: الجدول بيتكتب ويتقري من الدوال security definer بس.
-- مفيش أي عميل يقدر يقرا اشتراكات عميل تاني.
revoke all on table public.order_push_subscriptions from public, anon, authenticated;

-- المفتاح العام لـ VAPID: مش سر، المتصفح بيحتاجه عشان يعمل الاشتراك.
-- بيتحط من برّه وقت التنصيب (السكربت بيقراه من غير ما يتحفظ في الريبو).
insert into public.app_settings (key, value)
values ('vapid_public', '')
on conflict (key) do nothing;

create or replace function public.push_public_key()
returns text
language sql
stable
security definer
set search_path = ''
as $function$
  select coalesce((select s.value from public.app_settings s where s.key = 'vapid_public'), '')
$function$;

revoke all on function public.push_public_key() from public;
grant execute on function public.push_public_key() to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 2) العميل بيسجل اشتراكه بعد ما يبعت الطلب
--    بيتأكد بمفتاح الطلب (client_key) اللي معاه هو بس، زي متابعة الحالة.
-- ----------------------------------------------------------------------------
create or replace function public.register_order_push(
  p_order_id   uuid,
  p_client_key text,
  p_endpoint   text,
  p_p256dh     text,
  p_auth       text
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_order public.table_orders;
begin
  if coalesce(btrim(p_endpoint), '') = ''
     or coalesce(btrim(p_p256dh), '') = ''
     or coalesce(btrim(p_auth), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'الاشتراك ناقص.');
  end if;

  select * into v_order
  from public.table_orders o
  where o.id = p_order_id
    and o.client_key = coalesce(p_client_key, '');

  if not found then
    return jsonb_build_object('ok', false);
  end if;

  insert into public.order_push_subscriptions (order_id, endpoint, p256dh, auth)
  values (p_order_id, btrim(p_endpoint), btrim(p256dh), btrim(p_auth))
  on conflict (order_id) do update
    set endpoint = excluded.endpoint,
        p256dh   = excluded.p256dh,
        auth     = excluded.auth,
        sent_at  = null,
        attempts = 0;

  return jsonb_build_object('ok', true);
end;
$function$;

revoke all on function public.register_order_push(uuid, text, text, text, text) from public;
grant execute on function public.register_order_push(uuid, text, text, text, text) to anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 3) وظيفة الدقيقة: تبعت الإشعار للطلبات اللي اتقرر عليها
--    مابتلمسش الطلبات اللي لسه مستنية، ومابتكررش الإرسال.
-- ----------------------------------------------------------------------------
create or replace function public.order_push_tick()
returns integer
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_secret text;
  v_site   text;
  v_sent   integer := 0;
  r        record;
begin
  select value into v_secret from public.app_settings where key = 'push_secret';
  select value into v_site   from public.app_settings where key = 'public_site_url';

  if coalesce(v_secret, '') = '' or coalesce(v_site, '') = '' then
    return 0;
  end if;

  -- الطلب اللي وقته خلص ولسه مستني: بيتقفل زي ما صفحة المتابعة بتعمله
  update public.table_orders o
     set status = 'expired', decided_at = now()
   where o.status = 'pending'
     and o.expires_at < now()
     and exists (select 1 from public.order_push_subscriptions s where s.order_id = o.id and s.sent_at is null);

  for r in
    select s.id as sub_id,
           s.endpoint, s.p256dh, s.auth,
           o.id as order_id, o.status, o.total, o.currency, o.app_order_no,
           t.label as table_label, t.qr_token,
           b.name as branch_name
    from public.order_push_subscriptions s
    join public.table_orders o on o.id = s.order_id
    left join public.dining_tables t on t.id = o.table_id
    left join public.branches b on b.id = o.branch_id
    where s.sent_at is null
      and s.attempts < 3
      and s.created_at > now() - interval '1 day'
      and o.status in ('accepted', 'refused', 'expired')
  loop
    perform net.http_post(
      url := rtrim(v_site, '/') || '/api/push-order',
      headers := jsonb_build_object('Content-Type', 'application/json'),
      body := jsonb_build_object(
        'secret', v_secret,
        'endpoint', r.endpoint,
        'keys', jsonb_build_object('p256dh', r.p256dh, 'auth', r.auth),
        'tag', r.order_id,
        'url', rtrim(v_site, '/') || '/#/t/' || coalesce(r.qr_token, ''),
        'title', case r.status
                   when 'accepted' then 'طلبك اتأكد'
                   when 'refused' then 'الطلب ما اتقبلش'
                   else 'الطلب ماوصلش للكاشير'
                 end,
        'body', case r.status
                  when 'accepted' then
                    'المطبخ استلم طلبك' ||
                    case when coalesce(r.app_order_no, '') <> '' then ' — رقم الفاتورة ' || r.app_order_no else '' end
                  when 'refused' then
                    'الطلب ما اتقبلش. كلّم كابتن الصالة لو تحب تطلب حاجة تانية.'
                  else
                    'الطلب ما اتأكدش في الوقت. ارجع لكابتن الصالة أو ابعته تاني من نفس الرابط.'
                end
      )
    );

    update public.order_push_subscriptions
       set sent_at = now(), attempts = attempts + 1
     where id = r.sub_id;

    v_sent := v_sent + 1;
  end loop;

  -- اشتراكات قديمة بلا فايدة: بتتشال بعد يوم
  delete from public.order_push_subscriptions s
  where s.created_at < now() - interval '2 days';

  return v_sent;
end;
$function$;

revoke all on function public.order_push_tick() from public, anon, authenticated;
grant execute on function public.order_push_tick() to service_role;

-- ----------------------------------------------------------------------------
-- 4) الجدولة: كل دقيقة (نفس pg_cron اللي شغال لباقي الوظايف)
-- ----------------------------------------------------------------------------
do $cron$
begin
  if not exists (select 1 from pg_extension where extname = 'pg_cron') then
    raise notice 'pg_cron مش متاح على القاعدة دي: جدولة الإشعارات هتشتغل لما الامتداد يتفعّل.';
    return;
  end if;
  if exists (select 1 from cron.job where jobname = 'order-push-tick') then
    perform cron.unschedule('order-push-tick');
  end if;
  perform cron.schedule('order-push-tick', '* * * * *', 'select public.order_push_tick()');
end;
$cron$;
