import { supabase } from './supabase'

/** فرع زي ما لوحة المالك بتشوفه، مع حالة كود التنصيب. */
export interface InstallRow {
  id: string
  name: string
  code: string
  currency: string
  install_pending: boolean
  install_code_created_at: string | null
  install_code_used_at: string | null
  last_seen_at: string | null
  created_at: string
  require_install_code: boolean
}

export async function listInstallRows(): Promise<{ rows: InstallRow[]; error?: string }> {
  if (!supabase) return { rows: [], error: 'إعدادات Supabase ناقصة.' }
  const { data, error } = await supabase.rpc('list_branch_install_codes')
  if (error) return { rows: [], error: error.message }
  return { rows: (data ?? []) as InstallRow[] }
}

export async function createBranch(
  name: string,
  currency: string
): Promise<{ ok: boolean; error?: string; branchCode?: string; installCode?: string }> {
  if (!supabase) return { ok: false, error: 'إعدادات Supabase ناقصة.' }
  const { data, error } = await supabase.rpc('create_branch_for_owner', {
    p_name: name.trim(),
    p_currency: currency,
    p_timezone: currency === 'SAR' ? 'Asia/Riyadh' : 'Africa/Cairo'
  })
  if (error) return { ok: false, error: error.message }
  const result = data as { ok?: boolean; error?: string; branch_code?: string; install_code?: string } | null
  if (!result?.ok) return { ok: false, error: result?.error ?? 'مقدرناش نعمل الفرع.' }
  return { ok: true, branchCode: result.branch_code, installCode: result.install_code }
}

export async function reissueInstallCode(
  branchId: string
): Promise<{ ok: boolean; error?: string; installCode?: string }> {
  if (!supabase) return { ok: false, error: 'إعدادات Supabase ناقصة.' }
  const { data, error } = await supabase.rpc('reissue_install_code', { p_branch_id: branchId })
  if (error) return { ok: false, error: error.message }
  const result = data as { ok?: boolean; error?: string; install_code?: string } | null
  if (!result?.ok) return { ok: false, error: result?.error ?? 'مقدرناش نعمل كود جديد.' }
  return { ok: true, installCode: result.install_code }
}

/** لصاحب النظام بس: يشغّل شرط كود التنصيب لمتجر. */
export async function setShopInstallRequired(
  shopCode: string,
  on: boolean
): Promise<{ ok: boolean; error?: string }> {
  if (!supabase) return { ok: false, error: 'إعدادات Supabase ناقصة.' }
  const { data, error } = await supabase.rpc('admin_set_shop_install_required', {
    p_shop_code: shopCode.trim().toUpperCase(),
    p_on: on
  })
  if (error) return { ok: false, error: error.message }
  const result = data as { ok?: boolean; error?: string } | null
  if (!result?.ok) return { ok: false, error: result?.error ?? 'مقدرناش نغيّر الإعداد.' }
  return { ok: true }
}
