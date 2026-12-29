import { test, assert, eq, asRole, q, one, throws, ANON, claimsFor, IDS } from './run.mjs'
import { F } from './tests-rpc.mjs'

const CLIENT_RPC = [
  'dashboard_login_owner','dashboard_login_branch','dashboard_branches','dashboard_days','dashboard_day',
  'dashboard_trend','dashboard_ops','dashboard_request_sync','dashboard_session_info','dashboard_logout',
  'dashboard_change_password','dashboard_link_branch','dashboard_link_restaurant','dashboard_remove_branch',
  'public_complaint_shop','submit_complaint','public_menu','public_menu_revision','public_menu_order',
  'submit_menu_order','menu_order_status','public_table','submit_table_order','table_order_status',
  'is_platform_admin','list_device_requests','list_branch_devices','decide_device_request',
  'list_branch_install_codes','list_branch_menus','list_dining_tables','create_dining_table',
  'regenerate_table_token','set_dining_table_active','regenerate_menu_slug','create_branch_for_owner',
  'reissue_install_code','admin_set_shop_install_required','owner_complaints','owner_complaint_read',
  'branch_login','branch_session_data','branch_logout','branch_complaints','branch_complaint_link',
  'branch_complaint_read','ingest_hourly_summary','ingest_attendance','claim_sync_request',
  'claim_next_table_order','claim_next_menu_order','decide_table_order','decide_menu_order',
  'claim_order_detail_request','answer_order_detail','order_detail_result','set_branch_password',
  'register_branch','push_menu','push_branch_contacts',
  'public_home','dashboard_public_links'
]

const INTERNAL_ONLY = [
  'get_subscription_secret','issue_subscription_code','list_subscription_codes','dashboard_ip_key',
  'dashboard_note_failure','dashboard_clear_failures','dashboard_password_ok','dashboard_session_branch_ids',
  'dashboard_scoped_branch_ids','rate_ok','request_ip','maintenance_report','maintenance_time_column',
  'maintenance_is_protected','enforce_branch_subscription','link_account_to_branch','link_account_to_shop',
  'owner_account_shop_unhide','owner_branch_link_unhide','new_install_code','new_menu_slug','new_table_token',
  'ensure_menu_slug','device_state','assert_branch_device','branch_login_allowed','branch_login_note',
  'resolve_owner_account','shop_main_branch','dashboard_new_token','sync_owner_account_from_branch'
]

const canExec = async (db, fn) => (await one(db, `
  select exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
                 where n.nspname='public' and p.proname=$1
                   and has_function_privilege('anon', p.oid, 'EXECUTE')) ok`, [fn])).ok

test('anon لسه قادر ينادي كل الدوال اللي الموقع والتطبيق بيستخدموها', async (db) => {
  const missing = []
  for (const fn of CLIENT_RPC) if (!(await canExec(db, fn))) missing.push(fn)
  eq(missing, [], 'دوال الموقع اتقفلت بالغلط')
})

test('anon ما يقدرش ينادي الدوال الداخلية', async (db) => {
  const open = []
  for (const fn of INTERNAL_ONLY) if (await canExec(db, fn)) open.push(fn)
  eq(open, [], 'دوال داخلية مفتوحة لـ anon')
})

test('anon ما يقدرش ينادي دوال الأدمن وترجع بيانات', async (db) => {
  for (const sql of [
    `select public.list_device_requests(10)`,
    `select public.list_subscription_codes(10)`,
    `select public.list_branch_devices()`,
    `select public.get_subscription_secret()`,
    `select public.issue_subscription_code('A1', current_date)`,
    `select public.admin_set_shop_install_required('SHOPB00001', true)`
  ]) {
    const err = await asRole(db, 'anon', () => throws(() => db.query(sql)))
    assert(err, 'anon نفّذ: ' + sql)
  }
})

test('authenticated عادي ما يقدرش يستخدم دوال الأدمن', async (db) => {
  for (const sql of [`select public.list_device_requests(10)`, `select public.get_subscription_secret()`]) {
    const err = await asRole(db, 'authenticated', () => throws(() => db.query(sql)), claimsFor(IDS.ownerA, 'owner-a@test.local'))
    assert(err && /أدمن|مش متاح|permission/.test(err), 'حساب عادي نفّذ دالة أدمن: ' + sql)
  }
})
