import { isSupabaseConfigured } from '../lib/supabase'
import { mockSource } from './mock/source'
import { supabaseSource } from './supabase/source'
import type { DashboardSource } from './types'

/**
 * مكان تبديل مصدر البيانات الوحيد.
 * - من غير إعدادات Supabase: بيانات تجريبية محلية.
 * - بإعدادات Supabase: قراءة فقط من قاعدة EGSOFT.
 * - لما تيجي جداول الرفع كل ساعة: اتعمل ملف بنفس واجهة DashboardSource
 *   وحطه هنا، والشاشات مش هتتغير.
 */
export const dataSource: DashboardSource = isSupabaseConfigured ? supabaseSource : mockSource
