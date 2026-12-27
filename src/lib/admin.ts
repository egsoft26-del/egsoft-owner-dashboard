import { supabase } from './supabase'

/**
 * صفحة أكواد الاشتراك بتظهر لصاحب النظام بس.
 * الفحص الحقيقي على السيرفر: كل دالة في قاعدة البيانات بترفض أي حساب مش أدمن،
 * فالواجهة دي بتخفي الصفحة وخلاص، مش هي القفل.
 */
export interface IssuedCode {
  id: string
  branch_code: string
  branch_name: string | null
  period_month: string
  expires_on: string
  code: string
  issued_at: string
  issued_by_email: string | null
  revoked_at: string | null
  expired: boolean
}

export async function checkAdmin(): Promise<boolean> {
  if (!supabase) return false
  const { data, error } = await supabase.rpc('is_platform_admin')
  if (error) return false
  return data === true
}

export async function issueCode(
  branchCode: string,
  month: string
): Promise<{ ok: boolean; error?: string; code?: string; expiresOn?: string; branchFound?: boolean }> {
  if (!supabase) return { ok: false, error: 'إعدادات Supabase ناقصة.' }
  const monthDate = /^\d{4}-\d{2}$/.test(month) ? `${month}-01` : month
  const { data, error } = await supabase.rpc('issue_subscription_code', {
    p_branch_code: branchCode.trim().toUpperCase(),
    p_month: monthDate
  })
  if (error) return { ok: false, error: error.message }
  const result = data as
    | { ok?: boolean; error?: string; code?: string; expires_on?: string; branch_found?: boolean }
    | null
  if (!result?.ok) return { ok: false, error: result?.error ?? 'مقدرناش نصدر الكود.' }
  return {
    ok: true,
    code: result.code,
    expiresOn: result.expires_on,
    branchFound: result.branch_found
  }
}

export async function listCodes(limit = 200): Promise<{ rows: IssuedCode[]; error?: string }> {
  if (!supabase) return { rows: [], error: 'إعدادات Supabase ناقصة.' }
  const { data, error } = await supabase.rpc('list_subscription_codes', { p_limit: limit })
  if (error) return { rows: [], error: error.message }
  return { rows: (data ?? []) as IssuedCode[] }
}

/* ------------------------- طلبات نقل الأجهزة ------------------------- */

export interface DeviceRequest {
  id: string
  branch_id: string
  branch_name: string
  branch_code: string
  shop_name: string
  from_machine_id: string | null
  to_machine_id: string
  to_machine_label: string | null
  state: 'pending' | 'approved' | 'refused'
  decision: 'handover' | 'replacement' | 'refuse' | null
  requested_at: string
  decided_at: string | null
  decided_by_email: string | null
  refuse_reason: string | null
  handed_over_at: string | null
  handed_over_to_machine_id: string | null
}

export interface BranchDevice {
  branch_id: string
  branch_name: string
  branch_code: string
  shop_name: string
  approved_machine_id: string | null
  approved_machine_label: string | null
  approved_at: string | null
  last_seen_at: string | null
  handed_over_at: string | null
  handed_over_to_machine_id: string | null
  last_request_state: string | null
}

export async function listDeviceRequests(): Promise<{ rows: DeviceRequest[]; error?: string }> {
  if (!supabase) return { rows: [], error: 'إعدادات Supabase ناقصة.' }
  const { data, error } = await supabase.rpc('list_device_requests', { p_limit: 200 })
  if (error) return { rows: [], error: error.message }
  return { rows: Array.isArray(data) ? (data as DeviceRequest[]) : [] }
}

export async function listBranchDevices(): Promise<{ rows: BranchDevice[]; error?: string }> {
  if (!supabase) return { rows: [], error: 'إعدادات Supabase ناقصة.' }
  const { data, error } = await supabase.rpc('list_branch_devices')
  if (error) return { rows: [], error: error.message }
  return { rows: Array.isArray(data) ? (data as BranchDevice[]) : [] }
}

export type DeviceDecision = 'handover' | 'replacement' | 'refuse'

export async function decideDeviceRequest(
  requestId: string,
  decision: DeviceDecision,
  reason?: string
): Promise<{ ok: boolean; state?: string; decision?: string; error?: string }> {
  if (!supabase) return { ok: false, error: 'إعدادات Supabase ناقصة.' }
  const { data, error } = await supabase.rpc('decide_device_request', {
    p_request_id: requestId,
    p_decision: decision,
    p_reason: decision === 'refuse' ? reason?.trim() || 'مرفوض' : null
  })
  if (error) return { ok: false, error: error.message }
  const result = data as { ok?: boolean; state?: string; decision?: string; error?: string } | null
  return { ok: Boolean(result?.ok), state: result?.state, decision: result?.decision, error: result?.error }
}
