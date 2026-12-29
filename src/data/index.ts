import { isSupabaseConfigured } from '../lib/supabase'
import { hasSession } from '../lib/session'
import { mockSource } from './mock/source'
import { supabaseSource } from './supabase/source'
import { tokenSource } from './supabase/tokenSource'
import type { DashboardSource } from './types'

/**
 * مكان تبديل مصدر البيانات الوحيد.
 * - من غير إعدادات Supabase: بيانات تجريبية محلية.
 * - في جلسة موقع محفوظة (اسم مستخدم أو كود فرع): قراءة بدوال الجلسة،
 *   فاللي بيتفتح هو فروع الجلسة بس.
 * - غير كده بحساب إيميل: قراءة من متجره وكل فروعه.
 */
/**
 * البيانات التجريبية مش بديل تلقائي: لو الموقع مرفوع من غير إعدادات، لازم يقول
 * «مش متوصّل» بدل ما يعرض أرقام مش أرقامه. التجريبي بيتفتح بطلب صريح وقت البناء
 * (VITE_ALLOW_DEMO_BUILD=1).
 */
const allowDemo = import.meta.env.VITE_ALLOW_DEMO_BUILD === '1'

export const dataSource: DashboardSource = hasSession()
  ? tokenSource
  : isSupabaseConfigured
    ? supabaseSource
    : allowDemo
      ? mockSource
      : supabaseSource
