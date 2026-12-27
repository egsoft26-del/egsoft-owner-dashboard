import { isSupabaseConfigured } from '../lib/supabase'
import { readBranchSession } from '../lib/branchSession'
import { mockSource } from './mock/source'
import { supabaseSource } from './supabase/source'
import { branchSource } from './branch/source'
import type { DashboardSource } from './types'

/**
 * مكان تبديل مصدر البيانات الوحيد.
 * - جلسة فرع (كود + كلمة سر): الفرع بتاعه بس، من دالة واحدة بالتوكن.
 * - من غير إعدادات Supabase: بيانات تجريبية محلية.
 * - بإعدادات Supabase وحساب مالك: قراءة من متجره.
 * - لما تيجي جداول الرفع كل ساعة: اتعمل ملف بنفس واجهة DashboardSource
 *   وحطه هنا، والشاشات مش هتتغير.
 */
export const dataSource: DashboardSource = readBranchSession()
  ? branchSource
  : isSupabaseConfigured
    ? supabaseSource
    : mockSource
