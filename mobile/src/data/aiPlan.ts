import 'react-native-url-polyfill/auto';
import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import { openDatabaseAsync, type SQLiteDatabase } from 'expo-sqlite';

import type { Priority, Task, Unit } from '../domain/engine';
import type { Goal } from '../domain/model';
import { id } from './store';

const url = process.env.EXPO_PUBLIC_SUPABASE_URL;
const key = process.env.EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
export const aiConfigured = Boolean(url?.startsWith('https://') && key);
let client: SupabaseClient | undefined;
let storage: Promise<SQLiteDatabase> | undefined;

function authStorage() {
  storage ??= openDatabaseAsync('plan-mate-auth.db').then(async (db) => {
    await db.execAsync('CREATE TABLE IF NOT EXISTS auth_storage (key TEXT PRIMARY KEY, value TEXT NOT NULL)');
    return db;
  }).catch((error: unknown) => { storage = undefined; throw error; });
  return storage;
}

function supabase() {
  if (!aiConfigured || !url || !key) throw new Error('Supabase 연결 설정이 필요해요.');
  client ??= createClient(url, key, {
    auth: {
      storage: {
        async getItem(name: string) {
          const db = await authStorage();
          const row = await db.getFirstAsync<{ value: string }>('SELECT value FROM auth_storage WHERE key = ?', name);
          return row?.value ?? null;
        },
        async setItem(name: string, value: string) {
          const db = await authStorage();
          await db.runAsync('INSERT INTO auth_storage (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value', name, value);
        },
        async removeItem(name: string) {
          const db = await authStorage();
          await db.runAsync('DELETE FROM auth_storage WHERE key = ?', name);
        },
      },
      persistSession: true, autoRefreshToken: true, detectSessionInUrl: false,
    },
  });
  return client;
}

function record(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

const units = new Set(['minutes', 'count', 'pages', 'checklist']);

function parsePlan(payload: unknown) {
  if (!record(payload) || !Array.isArray(payload.milestones)) throw new Error('AI 계획 형식이 올바르지 않아요.');
  const titles: string[] = [];
  const rows: Record<string, unknown>[] = [];
  for (const milestone of payload.milestones) {
    if (!record(milestone) || !Array.isArray(milestone.tasks)) throw new Error('AI 작업 목록을 읽지 못했어요.');
    if (typeof milestone.title === 'string') titles.push(milestone.title);
    for (const task of milestone.tasks) {
      if (!record(task) || rows.length >= 200) throw new Error('AI 작업 형식이 올바르지 않아요.');
      rows.push(task);
    }
  }
  const mapped = new Map(rows.map((task) => [task.id, id()]));
  if (rows.length === 0 || mapped.size !== rows.length) throw new Error('AI 작업 목록을 읽지 못했어요.');
  const tasks: Task[] = rows.map((task, sortOrder) => {
    const taskId = typeof task.id === 'string' ? mapped.get(task.id) : undefined;
    if (!taskId || typeof task.title !== 'string' || typeof task.estimated_minutes !== 'number' ||
        !Number.isSafeInteger(task.estimated_minutes) || task.estimated_minutes < 1 ||
        typeof task.target_quantity !== 'number' || !Number.isFinite(task.target_quantity) || task.target_quantity <= 0 ||
        typeof task.splittable !== 'boolean' || !Array.isArray(task.dependencies) ||
        typeof task.completion_unit !== 'string' || !units.has(task.completion_unit) ||
        (task.priority !== 'required' && task.priority !== 'optional')) {
      throw new Error('AI 작업 형식이 올바르지 않아요.');
    }
    const dependsOn = task.dependencies.map((dependency: unknown) => {
      const parent = mapped.get(dependency);
      if (!parent) throw new Error('AI 선행 작업을 읽지 못했어요.');
      return parent;
    });
    return {
      id: taskId, title: task.title, estimatedMinutes: task.estimated_minutes,
      targetQuantity: task.target_quantity, priority: task.priority as Priority, splittable: task.splittable,
      unit: task.completion_unit as Unit, sortOrder, dependsOn,
    };
  });
  return {
    tasks, titles, fake: payload.provider === 'fake',
    notes: [payload.assumptions, payload.warnings].flatMap((items) =>
      Array.isArray(items) ? items.filter((item): item is string => typeof item === 'string') : []),
  };
}

export async function generatePlan(goal: Goal) {
  const api = supabase();
  const existing = await api.auth.getSession();
  if (existing.error) throw new Error('Supabase 세션을 확인할 수 없어요.');
  const signIn = existing.data.session ? null : await api.auth.signInAnonymously();
  const account = existing.data.session?.user.id ?? signIn?.data.user?.id;
  if (!account || signIn?.error) throw new Error('Supabase 게스트 계정을 연결하지 못했어요.');
  const registered = await api.from('goals').upsert({
    id: goal.id, user_id: account, title: goal.title, category: goal.category,
    description: goal.description, completion_criteria: goal.criteria, start_date: goal.startDate,
    deadline: goal.deadline,
  }, { onConflict: 'id', ignoreDuplicates: true });
  if (registered.error) throw new Error('서버에 목표 초안을 저장하지 못했어요.');
  const { data, error } = await api.functions.invoke<unknown>('generate-plan', {
    body: {
      goal_id: goal.id, title: goal.title, category: goal.category,
      completion_criteria: goal.criteria, deadline: goal.deadline, current_progress: goal.description,
    },
  });
  if (error) throw new Error('AI 계획을 받지 못했어요. 잠시 후 다시 시도하거나 템플릿을 사용해 주세요.');
  return parsePlan(data);
}
