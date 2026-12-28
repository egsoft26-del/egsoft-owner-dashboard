-- بيانات صناعية لمطعمين مختلفين (A و B) — مفيش أي بيانات حقيقية هنا.
insert into auth.users (id, email, encrypted_password) values
  ('11111111-1111-1111-1111-111111111111','owner-a@test.local', extensions.crypt('OwnerPass1!', extensions.gen_salt('bf',10))),
  ('22222222-2222-2222-2222-222222222222','owner-b@test.local', extensions.crypt('OwnerPass2!', extensions.gen_salt('bf',10)));

insert into public.shops (id, name, owner_id, code) values
  ('aaaaaaaa-0000-0000-0000-000000000001','مطعم أ', '11111111-1111-1111-1111-111111111111','SHOPA00001'),
  ('bbbbbbbb-0000-0000-0000-000000000001','مطعم ب', '22222222-2222-2222-2222-222222222222','SHOPB00001');

insert into public.branches (id, shop_id, name, code, ingest_key, complaint_token, owner_id, last_seen_at) values
  ('b0000000-0000-0000-0000-00000000000a','aaaaaaaa-0000-0000-0000-000000000001','فرع أ١','A1','key-a1','ctokA1','11111111-1111-1111-1111-111111111111', now()),
  ('b0000000-0000-0000-0000-00000000000b','aaaaaaaa-0000-0000-0000-000000000001','فرع أ٢','A2','key-a2','ctokA2','11111111-1111-1111-1111-111111111111', now()),
  ('b0000000-0000-0000-0000-00000000000c','bbbbbbbb-0000-0000-0000-000000000001','فرع ب١','B1','key-b1','ctokB1','22222222-2222-2222-2222-222222222222', now());

update public.branches set login_password_hash = extensions.crypt('BranchPass1!', extensions.gen_salt('bf',10))
 where id = 'b0000000-0000-0000-0000-00000000000a';

insert into public.owner_accounts (username, username_key, password_hash, shop_id, user_id) values
  ('ownera','ownera', extensions.crypt('OwnerPass1!', extensions.gen_salt('bf',10)), 'aaaaaaaa-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111111111'),
  ('ownerb','ownerb', extensions.crypt('OwnerPass2!', extensions.gen_salt('bf',10)), 'bbbbbbbb-0000-0000-0000-000000000001','22222222-2222-2222-2222-222222222222');

insert into public.hourly_summaries (shop_id, branch_id, bucket_hour, business_date, sales_total, orders_count, payload)
select b.shop_id, b.id, date_trunc('hour', now()), current_date, 100 + row_number() over (), 3, '{"note":"seed"}'::jsonb
from public.branches b;

insert into public.staff (shop_id, branch_id, name, role) values
  ('aaaaaaaa-0000-0000-0000-000000000001','b0000000-0000-0000-0000-00000000000a','موظف أ','cashier'),
  ('bbbbbbbb-0000-0000-0000-000000000001','b0000000-0000-0000-0000-00000000000c','موظف ب','cashier');

insert into public.attendance (shop_id, branch_id, staff_id, work_date, check_in_at, status)
select s.shop_id, s.branch_id, s.id, current_date, now(), 'present' from public.staff s;

insert into public.complaints (shop_id, branch_id, rating, reason, body) values
  ('aaaaaaaa-0000-0000-0000-000000000001','b0000000-0000-0000-0000-00000000000a',2,'wait','شكوى أ'),
  ('bbbbbbbb-0000-0000-0000-000000000001','b0000000-0000-0000-0000-00000000000c',1,'food','شكوى ب');

insert into public.menus (branch_id, shop_id, menu_revision, is_published) values
  ('b0000000-0000-0000-0000-00000000000a','aaaaaaaa-0000-0000-0000-000000000001',1,true);

insert into public.menu_items (branch_id, category_id, item_id, name, price) values
  ('b0000000-0000-0000-0000-00000000000a','cat1','item1','صنف أ', 50);

insert into public.dining_tables (branch_id, label, qr_token) values
  ('b0000000-0000-0000-0000-00000000000a','T1','tabletoka1'),
  ('b0000000-0000-0000-0000-00000000000c','T1','tabletokb1');

update public.branches set menu_slug = 'menua1' where id = 'b0000000-0000-0000-0000-00000000000a';

-- حساب من غير كلمة سر — لاختبار إن رسالة الدخول ما بتفرّقش بينه وبين حساب مش موجود
insert into public.owner_accounts (username, username_key, password_hash) values ('nopass','nopass', null);
