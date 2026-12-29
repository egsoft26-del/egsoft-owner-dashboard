-- نسخة محلية من اللي Supabase بيعمله قبل ملفات المشروع: الأدوار، ومخطط auth،
-- وpg_cron، وصلاحيات public الافتراضية (anon/authenticated عليهم كل حاجة والجدول
-- بيفضل محمي بـ RLS بس — ده اللي بيخلي اختبار الـ RLS حقيقي مش شكلي).
do $$ begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin noinherit; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin noinherit; end if;
  if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role nologin noinherit bypassrls; end if;
  if not exists (select 1 from pg_roles where rolname='authenticator') then create role authenticator noinherit login; end if;
end $$;
grant anon, authenticated, service_role to authenticator;
create schema if not exists auth;
create schema if not exists extensions;
create schema if not exists cron;
grant usage on schema public, auth, extensions to anon, authenticated, service_role;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;
create table if not exists auth.users(
  id uuid primary key, email text unique, encrypted_password text,
  created_at timestamptz default now(), updated_at timestamptz default now());
create or replace function auth.jwt() returns jsonb language sql stable as $$
  select coalesce(nullif(current_setting('request.jwt.claims', true),''),'{}')::jsonb $$;
create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(coalesce(auth.jwt()->>'sub',''),'')::uuid $$;
create or replace function auth.role() returns text language sql stable as $$
  select coalesce(nullif(current_setting('request.jwt.claim.role',true),''), auth.jwt()->>'role') $$;
create or replace function auth.email() returns text language sql stable as $$
  select coalesce(auth.jwt()->>'email','') $$;
grant select on auth.users to authenticated, service_role;
create table if not exists cron.job(jobid bigserial primary key, schedule text, command text, nodename text, nodeport int, database text, username text, active boolean default true, jobname text);
create or replace function cron.schedule(p text, s text) returns bigint language sql as $$ insert into cron.job(jobname,schedule,command) values (p,s,'') returning jobid $$;
create or replace function cron.schedule(p text, s text, c text) returns bigint language sql as $$ insert into cron.job(jobname,schedule,command) values (p,s,c) returning jobid $$;
create or replace function cron.alter_job(job_id bigint, schedule text default null, command text default null) returns void language sql as $$
  update cron.job set schedule=coalesce(alter_job.schedule,schedule), command=coalesce(alter_job.command,command) where jobid=job_id $$;
create or replace function cron.unschedule(p bigint) returns boolean language sql as $$ delete from cron.job where jobid=p returning true $$;
-- pg_cron عنده نسخة بتاخد اسم الوظيفة كمان (الملفات بتستخدمها عشان إعادة التنفيذ ما تعملش وظيفة مكررة)
create or replace function cron.unschedule(p text) returns boolean language sql as $$ delete from cron.job where jobname=p returning true $$;
grant usage on schema cron to anon, authenticated, service_role;

-- pg_net: مش موجود بره Supabase، فبنعمل نسخة محلية بنفس التوقيع اللي الملفات بتنادي بيه.
create schema if not exists net;
create table if not exists net.http_request_queue(
  id bigserial primary key, method text, url text, body text, headers jsonb, created_at timestamptz default now());
create or replace function net.http_post(url text, body jsonb default '{}'::jsonb, params jsonb default '{}'::jsonb, headers jsonb default '{}'::jsonb, timeout_milliseconds integer default 5000)
returns bigint language sql as $$
  insert into net.http_request_queue(method, url, body, headers)
  values ('POST', url, body::text, headers) returning id $$;
grant usage on schema net to anon, authenticated, service_role;
