-- ============================================================================
-- EG SOFT — خطوة 19 من 29: عمر الاحتفاظ ووظايف pg_cron
--
-- الملف الأصلي في المستودع: egsoft-dashboard-retention.sql
-- آمن لو اتنفّذ أكتر من مرة. نفّذ ملفات المجلد بالترتيب الرقمي.
-- ============================================================================

-- ============================================================================
-- EGSOFT · Owner Dashboard — عمر الاحتفاظ بالبيانات (تنظيف يومي بالعمر)
-- ملف تكميلي. بيتنفّذ بعد egsoft-dashboard-maintenance.sql (وبعد
-- egsoft-dashboard-complaints.sql اللي بيعمل جدول الشكاوى).
-- آمن لو اتنفّذ أكتر من مرة.
--
-- اللي بيضيفه:
--   1) عمود maintenance_tables.retention_days: أقصى عمر للصف في الجدول.
--      فاضي = مفيش حد بالعمر، والتنظيف بالحجم هو اللي شغال عليه بس.
--   2) الشكاوى: 30 يوم. أي شكوى عدّى عليها 30 يوم بتتمسح من القاعدة نفسها.
--   3) run_retention_cleanup(): بيمسح كل صف عدّى عليه retention_days،
--      كل يوم، مهما كان حجم القاعدة.
--   4) وظيفة pg_cron يومية الساعة 02:25 تشغّل الدالة دي (ومعاها وظيفتين
--      التنظيف بالحجم والتجميع اللي كانوا في المشروع الشغال بس).
--
-- الفرق بينه وبين run_storage_cleanup:
--   • run_storage_cleanup بيشتغل بس لما حجم البيانات يعدّي الهدف
--     (450 ميجا × 80%) وساعتها بيمسح الأقدم من keep_months (3 شهور).
--     يعني قاعدة صغيرة ممكن تقعد سنين من غير ما تمسح حاجة.
--   • run_retention_cleanup بيمسح بالعمر بس، كل يوم، مهما كان الحجم —
--     وده اللي بيخلي التخزين ثابت.
--
-- نفس القواعد: الجداول المحمية (maintenance_is_protected) مابتتنضفش،
-- عمود الوقت بيتحدد من maintenance_tables.time_column أو بيتكشف تلقائيًا،
-- وكل تشغيلة بتتسجل في maintenance_audit.
--
-- اتنفّذ على المشروع الشغال يوم 2026-12-28. أي تغيير هنا لازم يتنفّذ على
-- المشروع كمان، والعكس.
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- 1) عمود عمر الاحتفاظ
-- ----------------------------------------------------------------------------
alter table public.maintenance_tables
  add column if not exists retention_days integer;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'maintenance_tables_retention_days_check'
      and conrelid = 'public.maintenance_tables'::regclass
  ) then
    alter table public.maintenance_tables
      add constraint maintenance_tables_retention_days_check
      check (retention_days is null or (retention_days between 1 and 3650));
  end if;
end
$$;

comment on column public.maintenance_tables.retention_days is
  'أقصى عمر للصف بالأيام قبل ما run_retention_cleanup يمسحه. فاضي = مفيش حد بالعمر.';

-- ----------------------------------------------------------------------------
-- 2) الشكاوى: 30 يوم
--    لو الصف موجود بالفعل بنحط القيمة لو فاضية بس، عشان إعادة تنفيذ الملف
--    ما ترجّعش قيمة اتغيّرت بعدين.
-- ----------------------------------------------------------------------------
insert into public.maintenance_tables (table_name, time_column, retention_days, notes)
values ('complaints', 'created_at', 30, 'customer complaints')
on conflict (table_name) do update
  set time_column    = coalesce(maintenance_tables.time_column, excluded.time_column),
      retention_days = coalesce(maintenance_tables.retention_days, excluded.retention_days);

-- ----------------------------------------------------------------------------
-- 3) التنظيف بالعمر
--    بيدور على كل جدول في maintenance_tables ليه retention_days، بيمسح اللي
--    أقدم من العمر ده على دفعات (batch_size من maintenance_config)، وبيسجل
--    النتيجة في maintenance_audit.
-- ----------------------------------------------------------------------------
create or replace function public.run_retention_cleanup()
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  cfg       record;
  v_rec     record;
  v_cutoff  timestamptz;
  v_batch   integer;
  v_rows    bigint;
  v_table   bigint;
  v_total   bigint := 0;
  v_tables  jsonb := '[]'::jsonb;
  v_err     text;
begin
  select * into cfg from public.maintenance_config where id;

  if cfg is null then
    return jsonb_build_object('ok', false, 'reason', 'maintenance_config has no row');
  end if;

  if not cfg.enabled then
    return jsonb_build_object('ok', true, 'enabled', false);
  end if;

  -- مش بنستنى ورا التطبيق: لو الجدول مقفول بنسيبه لبكرة
  perform set_config('lock_timeout', '5s', true);
  v_batch := greatest(coalesce(cfg.batch_size, 5000), 100);

  for v_rec in
    select t.table_name,
           coalesce(t.time_column, public.maintenance_time_column(t.table_name)) as tcol,
           t.retention_days
    from public.maintenance_tables t
    where t.enabled
      and t.retention_days is not null
    order by t.table_name
  loop
    -- عمود وقت نقدر نرتب بيه
    if v_rec.tcol is null then
      insert into public.maintenance_audit (outcome, table_name, detail)
      values ('retention_skipped', v_rec.table_name,
              'no timestamp column found; set maintenance_tables.time_column for this table');
      continue;
    end if;

    -- أبدًا مش بنلمس جداول المحل والفرع والمنيو والموظفين والأجهزة
    if public.maintenance_is_protected(v_rec.table_name) then
      insert into public.maintenance_audit (outcome, table_name, detail)
      values ('retention_refused', v_rec.table_name,
              'table name matches the protected list');
      continue;
    end if;

    v_cutoff := now() - make_interval(days => v_rec.retention_days);
    v_table  := 0;
    v_err    := null;

    loop
      v_rows := -1;
      begin
        execute format(
          'with victims as (
             select ctid from public.%1$I
             where %2$I < $1
             order by %2$I
             limit $2
           )
           delete from public.%1$I t using victims v where t.ctid = v.ctid',
          v_rec.table_name, v_rec.tcol)
          using v_cutoff, v_batch;
        get diagnostics v_rows = row_count;
      exception when others then
        v_err  := sqlerrm;
        v_rows := -1;
      end;

      exit when v_rows < 0;   -- فشل الحذف: بنسيب الجدول زي ما هو
      exit when v_rows = 0;
      v_table := v_table + v_rows;
    end loop;

    if v_err is not null then
      insert into public.maintenance_audit (outcome, table_name, rows_deleted, detail)
      values ('retention_failed', v_rec.table_name, nullif(v_table, 0),
              'delete failed, table left alone: ' || v_err);
      continue;
    end if;

    if v_table > 0 then
      begin
        execute format('analyze public.%I', v_rec.table_name);
      exception when others then
        null;
      end;
    end if;

    v_total  := v_total + v_table;
    v_tables := v_tables || jsonb_build_object(
      'table', v_rec.table_name,
      'days', v_rec.retention_days,
      'cutoff', to_char(v_cutoff, 'YYYY-MM-DD'),
      'rows_deleted', v_table);

    insert into public.maintenance_audit (outcome, table_name, rows_deleted, detail)
    values (case when v_table > 0 then 'retention' else 'retention_nothing' end,
            v_rec.table_name, v_table,
            format('deleted %s row(s) older than %s days (cutoff %s)',
                   v_table, v_rec.retention_days, to_char(v_cutoff, 'YYYY-MM-DD')));
  end loop;

  return jsonb_build_object(
    'ok', true,
    'rows_deleted', v_total,
    'tables', v_tables);
end
$function$;

revoke all on function public.run_retention_cleanup() from public;
grant execute on function public.run_retention_cleanup() to service_role;

-- ----------------------------------------------------------------------------
-- 4) التشغيل اليومي 02:25 (بعد التنظيف بالحجم 02:15 والتجميع 02:20)
--
-- المهمتين التانيين (التنظيف بالحجم والتجميع) كانوا موجودين في المشروع الشغال
-- بس ومش في أي ملف، فإعادة بناء المشروع من الملفات كانت بتطلّع قاعدة من غير
-- التنظيف اليومي. بيتعملوا هنا لو مش موجودين، وما بيتغيّروش لو موجودين.
-- ----------------------------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    if not exists (select 1 from cron.job where jobname = 'storage-cleanup-daily') then
      perform cron.schedule('storage-cleanup-daily', '15 2 * * *',
                            'select public.run_storage_cleanup();');
    end if;

    if not exists (select 1 from cron.job where jobname = 'egsoft-rollup-old-hours') then
      perform cron.schedule('egsoft-rollup-old-hours', '20 2 * * *',
                            'select public.rollup_old_hours(120)');
    end if;

    if exists (select 1 from cron.job where jobname = 'egsoft-retention-daily') then
      perform cron.alter_job((select jobid from cron.job where jobname = 'egsoft-retention-daily'),
                             schedule => '25 2 * * *',
                             command  => 'select public.run_retention_cleanup();');
    else
      perform cron.schedule('egsoft-retention-daily', '25 2 * * *',
                            'select public.run_retention_cleanup();');
    end if;
  end if;
end
$$;

commit;
