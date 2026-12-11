import { getRandomBytes } from 'expo-crypto';
import { openDatabaseAsync, type SQLiteDatabase } from 'expo-sqlite';
import {
  completion, goalProgress, logicalDate, minutesOn, recoveries, schedule, statusRank,
  type Calendar, type LogicalDate, type RecoveryKind, type Schedule, type ScheduleInput,
} from '../domain/engine';
import {
  initialState, type Execution, type Goal, type Mode, type SavedState, type Session,
  type SkipReason, type State, type Version, type XpTransaction,
} from '../domain/model';

export function id(now = Date.now()): string {
  const bytes = getRandomBytes(16);
  for (let index = 5; index >= 0; index--) {
    bytes[index] = now % 256;
    now = Math.floor(now / 256);
  }
  bytes[6] = (bytes[6] & 15) | 112;
  bytes[8] = (bytes[8] & 63) | 128;
  const hex = Array.from(bytes, (item) => item.toString(16).padStart(2, '0')).join('');
  return [hex.slice(0, 8), hex.slice(8, 12), hex.slice(12, 16), hex.slice(16, 20), hex.slice(20)].join('-');
}

export function effectiveLogs(state: State, goalId = state.goal?.id) {
  const reversed = new Set(state.logs.map((record) => record.reversesId));
  return state.logs.filter((record) => record.goalId === goalId && !record.reversesId && !reversed.has(record.id));
}

export function quantities(logs: Execution[]) {
  const collected = new Map<string, number>();
  for (const log of logs) collected.set(log.taskId, (collected.get(log.taskId) ?? 0) + log.quantity);
  return collected;
}

export function inputFor(state: State, goal: Goal, today: LogicalDate): ScheduleInput {
  const actual = effectiveLogs(state, goal.id);
  const daily = actual.filter((log) => log.date === today);
  return {
    today, startDate: goal.startDate, deadline: goal.deadline, tasks: goal.tasks,
    quantities: quantities(actual), calendar: goal.calendar, minBlockMinutes: 15,
    todayUsedMinutes: daily.reduce((total, log) => total + log.minutes, 0),
    todaySkipped: new Set(daily.filter((log) => log.skipReason).map((log) => log.taskId)),
  };
}

export function currentVersions(state: State) {
  return state.versions.filter((version) => version.goalId === state.goal?.id);
}

export function blocksOn(state: State, date: LogicalDate, goalId = state.goal?.id) {
  const version = state.versions.findLast((item) =>
    item.goalId === goalId && item.effectiveFrom <= date &&
    (item.status === 'active' || item.status === 'superseded'));
  return version?.plan.blocks.filter((block) => block.date === date) ?? [];
}

export function freeRecoveries(state: State) {
  return Math.max(0, 2 - state.versions.filter((version) => version.recovery).length);
}

export function elapsed(session: Session, now: number) {
  return Math.max(0, (session.pausedAt ?? now) - session.startedAt - session.pausedTotal);
}

function calculatedXp(state: State, goal: Goal, date: LogicalDate): number {
  const actual = effectiveLogs(state, goal.id);
  const totals = quantities(actual);
  const logsOnDate = actual.filter((log) => log.date === date);
  const tracked = logsOnDate.filter((log) => log.sessionId);
  const cap = state.logs.find((log) => log.goalId === goal.id && log.date === date &&
    log.dailyXpLimit !== undefined)?.dailyXpLimit ?? Math.floor(minutesOn(goal.calendar, date) * 1.5);
  const focus = Math.min(cap, tracked.reduce((sum, log) => sum + log.minutes, 0));
  const completed = goal.tasks.filter((task) =>
    task.unit !== 'minutes' && completion(task, totals.get(task.id) ?? 0) >= 1).length;
  const activeBlockVersions = state.versions.filter((version) => version.goalId === goal.id &&
    version.effectiveFrom <= date && (version.status === 'active' || version.status === 'superseded'));
  const baselineDate = activeBlockVersions.at(-1)?.effectiveFrom;
  const dailyPlan = activeBlockVersions.find((version) => version.effectiveFrom === baselineDate);
  const required = new Set(goal.tasks.filter((task) => task.priority === 'required').map((task) => task.id));
  const missions = dailyPlan?.plan.blocks.filter((block) => block.date === date && required.has(block.taskId)) ?? [];
  const dailyTotals = quantities(logsOnDate);
  const bonus = missions.length > 0 && missions.every((block) =>
    (dailyTotals.get(block.taskId) ?? 0) + 1e-9 >= block.quantity) ? 20 : 0;
  return focus + completed * 10 + bonus + (goalProgress(goal.tasks, totals) >= 1 ? 300 : 0);
}

interface Commit {
  state: State;
  versions?: Version[];
  log?: Execution;
  xp?: XpTransaction;
}

function reversion(
  state: State, goal: Goal, today: LogicalDate, now: number, reason: string,
  approved = false, recovery = false, plan = schedule(inputFor(state, goal, today)),
): Commit {
  const history = state.versions.filter((item) => item.goalId === goal.id);
  const active = history.find((item) => item.status === 'active');
  if (active && active.effectiveFrom > today) {
    throw new Error('현재 계획의 적용일 이후에 변경할 수 있어요.');
  }
  const apply = approved || !active || statusRank[plan.status] <= statusRank[active.plan.status];
  const version: Version = {
    id: id(now), goalId: goal.id, number: (history.at(-1)?.number ?? 0) + 1,
    baseId: active?.id, effectiveFrom: today, createdAt: now, reason, recovery, plan,
    status: apply ? 'active' : 'pending',
  };
  const changes: Version[] = [];
  const versions = state.versions.map((existing) => {
    if (existing.goalId !== goal.id) return existing;
    let status = existing.status;
    if (status === 'pending') status = 'rejected';
    else if (status === 'active' && apply) status = 'superseded';
    if (status === existing.status) return existing;
    const changed = { ...existing, status };
    changes.push(changed);
    return changed;
  });
  const taskHistory = { ...state.taskHistory };
  for (const task of goal.tasks) taskHistory[task.id] = task.title;
  return {
    state: { ...state, goal, taskHistory, lastRollover: today, versions: [...versions, version] },
    versions: [...changes, version],
  };
}

function rollover(state: State, now: number, force = false, reason = '논리적 날짜 변경'): Commit {
  const today = logicalDate(now, state.dayStart);
  const active = currentVersions(state).find((version) => version.status === 'active');
  if (!state.goal || state.goal.paused || (active && active.effectiveFrom > today) ||
      (!force && state.lastRollover === today)) return { state };
  return reversion(state, state.goal, today, now, reason);
}

type Row = { payload: string };
let dbPromise: Promise<SQLiteDatabase> | undefined;
function database() {
  dbPromise ??= openDatabaseAsync('plan-mate-expo.db').then(async (db) => {
    await db.execAsync(`
      PRAGMA journal_mode = WAL;
      PRAGMA foreign_keys = ON;
      CREATE TABLE IF NOT EXISTS app_state (id INTEGER PRIMARY KEY CHECK (id = 1), payload TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS execution_logs (
        id TEXT PRIMARY KEY, session_id TEXT UNIQUE, reverses_id TEXT UNIQUE REFERENCES execution_logs(id),
        payload TEXT NOT NULL
      );
      CREATE TRIGGER IF NOT EXISTS execution_no_update BEFORE UPDATE ON execution_logs
        BEGIN SELECT RAISE(ABORT, 'append-only execution log'); END;
      CREATE TRIGGER IF NOT EXISTS execution_no_delete BEFORE DELETE ON execution_logs
        BEGIN SELECT RAISE(ABORT, 'append-only execution log'); END;
      CREATE TABLE IF NOT EXISTS plan_versions (
        id TEXT PRIMARY KEY, goal_id TEXT NOT NULL, number INTEGER NOT NULL, status TEXT NOT NULL,
        payload TEXT NOT NULL, UNIQUE (goal_id, number)
      );
      CREATE UNIQUE INDEX IF NOT EXISTS active_per_goal ON plan_versions(goal_id) WHERE status = 'active';
      CREATE TABLE IF NOT EXISTS xp_transactions (
        event_id TEXT PRIMARY KEY REFERENCES execution_logs(id), payload TEXT NOT NULL
      );
    `);
    return db;
  }).catch((error: unknown) => {
    dbPromise = undefined;
    throw error;
  });
  return dbPromise;
}

function decode<T>(row: Row): T {
  return JSON.parse(row.payload) as T;
}

async function read(): Promise<State> {
  const db = await database();
  const saved = await db.getFirstAsync<Row>('SELECT payload FROM app_state WHERE id = 1');
  const logs = await db.getAllAsync<Row>('SELECT payload FROM execution_logs ORDER BY rowid');
  const versions = await db.getAllAsync<Row & { status: Version['status'] }>(
    'SELECT payload, status FROM plan_versions ORDER BY rowid',
  );
  const xp = await db.getAllAsync<Row>('SELECT payload FROM xp_transactions ORDER BY rowid');
  return {
    ...initialState, ...(saved ? decode<Partial<SavedState>>(saved) : {}),
    logs: logs.map(decode<Execution>), xp: xp.map(decode<XpTransaction>),
    versions: versions.map((row) => ({ ...decode<Version>(row), status: row.status })),
  };
}

async function persist(commit: Commit) {
  const db = await database();
  const { logs, versions, xp, ...saved } = commit.state;
  await db.withTransactionAsync(async () => {
    if (commit.log) {
      await db.runAsync(
        'INSERT INTO execution_logs (id, session_id, reverses_id, payload) VALUES (?, ?, ?, ?)',
        commit.log.id, commit.log.sessionId ?? null, commit.log.reversesId ?? null, JSON.stringify(commit.log),
      );
    }
    if (commit.xp) {
      await db.runAsync('INSERT INTO xp_transactions (event_id, payload) VALUES (?, ?)',
        commit.xp.eventId, JSON.stringify(commit.xp));
    }
    for (const version of commit.versions ?? []) {
      await db.runAsync(
        'INSERT INTO plan_versions (id, goal_id, number, status, payload) VALUES (?, ?, ?, ?, ?) ' +
        'ON CONFLICT(id) DO UPDATE SET status = excluded.status',
        version.id, version.goalId, version.number, version.status, JSON.stringify(version),
      );
    }
    await db.runAsync(
      'INSERT INTO app_state (id, payload) VALUES (1, ?) ON CONFLICT(id) DO UPDATE SET payload = excluded.payload',
      JSON.stringify(saved),
    );
  });
}

type Snapshot = { state: State | null; error: string | null };
interface ExecutionInput {
  taskId: string;
  quantity: number;
  minutes: number;
  note: string;
  skipReason?: SkipReason;
  sessionId?: string;
  endedAt?: number;
}

class PlannerStore {
  private snapshot: Snapshot = { state: null, error: null };
  private listeners = new Set<() => void>();
  private queue = Promise.resolve();

  subscribe = (listener: () => void) => {
    this.listeners.add(listener);
    return () => { this.listeners.delete(listener); };
  };
  getSnapshot = () => this.snapshot;

  private notify(snapshot: Snapshot) {
    this.snapshot = snapshot;
    this.listeners.forEach((listener) => listener());
  }

  private enqueue<T>(operation: () => Promise<T>): Promise<T> {
    const next = this.queue.then(operation);
    this.queue = next.then(() => undefined, () => undefined);
    return next;
  }

  initialize = () => this.enqueue(async () => {
    if (this.snapshot.state) return;
    this.notify({ state: null, error: null });
    try {
      const current = await read();
      const commit = rollover(current, Date.now());
      if (commit.state !== current) await persist(commit);
      this.notify({ state: commit.state, error: null });
    } catch {
      this.notify({ state: null, error: '기기 저장소를 열 수 없어요.' });
    }
  });

  private update(change: (state: State, now: number) => Commit) {
    return this.enqueue(async () => {
      const state = this.snapshot.state;
      if (!state) throw new Error('저장소를 준비하고 있어요.');
      const commit = change(state, Date.now());
      if (commit.state === state) return;
      try {
        await persist(commit);
      } catch {
        throw new Error('변경을 기기에 저장하지 못했어요. 다시 시도해 주세요.');
      }
      this.notify({ state: commit.state, error: null });
    });
  }

  refresh = () => this.update(rollover);
  finishOnboarding = () => this.update((state) => ({ state: { ...state, onboarded: true } }));

  createGoal = (goal: Goal) => this.update((state, now) => {
    if (state.goal) throw new Error('진행 중인 목표가 있습니다.');
    const today = logicalDate(now, state.dayStart);
    return reversion(state, { ...goal, startDate: today }, today, now, '첫 계획 승인', true);
  });

  saveSettings = (settings: Partial<Pick<State, 'dayStart' | 'reminderMinutes' | 'quietStart' | 'quietEnd'>>) =>
    this.update((state, now) => {
      const updated = { ...state, ...settings };
      return settings.dayStart !== undefined ? rollover(updated, now, true, '하루 시작 시간 변경') : { state: updated };
    });

  setAvailability = (settings: { weekly?: Calendar['weekly']; exceptions?: Calendar['exceptions'] }) =>
    this.update((state, now) => {
      if (!state.goal) return { state };
      const calendar = { ...state.goal.calendar, ...settings };
      return rollover({ ...state, goal: { ...state.goal, calendar } }, now, true, '가용 시간 변경');
    });

  changeDateAvailability = (date: LogicalDate, minutes: number) => this.update((state, now) => {
    const goal = state.goal;
    if (!goal) return { state };
    if (date < logicalDate(now, state.dayStart)) throw new Error('지난 날짜의 가용 시간은 변경할 수 없어요.');
    const calendar = { ...goal.calendar, exceptions: { ...goal.calendar.exceptions, [date]: minutes } };
    return rollover({ ...state, goal: { ...goal, calendar } }, now, true, '날짜 가용 시간 변경');
  });

  approvePending = (versionId: string) => this.update((state, now) => {
    if (!state.goal || !currentVersions(state).some((version) => version.id === versionId && version.status === 'pending')) {
      throw new Error('계획이 변경됐어요. 대안을 다시 확인해 주세요.');
    }
    return reversion(state, state.goal, logicalDate(now, state.dayStart), now, '대기 계획 승인', true);
  });

  recover = (kind: RecoveryKind, excluded: Set<string>) => this.update((state, now) => {
    const goal = state.goal;
    if (!goal || goal.paused || freeRecoveries(state) === 0) throw new Error('사용 가능한 무료 복구가 없어요.');
    const today = logicalDate(now, state.dayStart);
    const option = recoveries(inputFor(state, goal, today), excluded).find((item) => item.kind === kind);
    if (!option) throw new Error('대안을 다시 선택해 주세요.');
    if (state.session && (kind === 'pause' || !option.input.tasks.some((task) => task.id === state.session?.taskId))) {
      throw new Error('진행 중인 타이머를 종료한 다음 변경해 주세요.');
    }
    const updated = {
      ...goal, tasks: option.input.tasks, deadline: option.input.deadline, paused: kind === 'pause',
      calendar: kind === 'pause' ? goal.calendar : option.input.calendar,
    };
    return reversion(state, updated, today, now, '복구 제안 승인', true, true, option.plan);
  });

  resumeGoal = () => this.update((state, now) => {
    if (!state.goal?.paused) return { state };
    return reversion(state, { ...state.goal, paused: false }, logicalDate(now, state.dayStart), now, '목표 다시 시작', true);
  });

  start = (taskId: string, targetMinutes: number, mode: Mode) => this.update((state, now) => {
    if (state.session) throw new Error('이미 진행 중인 타이머가 있어요.');
    if (!state.goal || state.goal.paused || !state.goal.tasks.some((task) => task.id === taskId) ||
        !Number.isSafeInteger(targetMinutes) || targetMinutes < 1 || targetMinutes > 1440) {
      throw new Error('작업과 목표 시간을 확인해 주세요.');
    }
    return { state: { ...state, session: {
      id: id(now), taskId, targetMinutes, mode, startedAt: now, pausedTotal: 0,
    } } };
  });

  togglePause = () => this.update((state, now) => {
    const session = state.session;
    if (!session) return { state };
    return { state: { ...state, session: session.pausedAt === undefined
      ? { ...session, pausedAt: now }
      : { ...session, pausedAt: undefined, pausedTotal: session.pausedTotal + Math.max(0, now - session.pausedAt) },
    } };
  });

  record = (input: ExecutionInput) => this.update((state, now) => {
    const goal = state.goal;
    const task = goal?.tasks.find((item) => item.id === input.taskId);
    if (!goal || !task) throw new Error('작업이 변경됐어요.');
    const session = input.sessionId ? state.session : null;
    if (input.sessionId && (!session || session.id !== input.sessionId || session.taskId !== input.taskId)) {
      throw new Error('이미 종료된 타이머입니다.');
    }
    const endedAt = Math.max(input.endedAt ?? now, session?.startedAt ?? 0);
    const minutes = session ? Math.floor(elapsed(session, endedAt) / 60_000) : input.minutes;
    if (!Number.isFinite(input.quantity) || input.quantity < 0 ||
        !Number.isSafeInteger(minutes) || minutes < 0 ||
        (minutes === 0 && input.quantity === 0 && !input.skipReason && !session)) {
      throw new Error('실행량 또는 미실행 사유를 입력해 주세요.');
    }
    const date = logicalDate(endedAt, state.dayStart);
    const log: Execution = {
      id: id(now), goalId: goal.id, taskId: task.id, date,
      startedAt: session?.startedAt ?? endedAt - minutes * 60_000, endedAt,
      minutes, quantity: input.quantity, note: input.note,
      mode: session?.mode ?? 'normal', sessionId: session?.id,
      dailyXpLimit: session ? Math.floor(minutesOn(goal.calendar, date) * 1.5) : undefined,
      skipReason: input.skipReason,
    };
    return this.appendRecord(state, goal, log, now, session !== null);
  });

  reverse = (logId: string) => this.update((state, now) => {
    const goal = state.goal;
    const original = effectiveLogs(state).find((log) => log.id === logId);
    if (!goal || !original) throw new Error('이미 정정됐거나 다른 목표의 기록입니다.');
    const log: Execution = {
      ...original, id: id(now), endedAt: Math.max(now, original.startedAt),
      minutes: -original.minutes, quantity: -original.quantity,
      sessionId: undefined, dailyXpLimit: undefined, reversesId: original.id,
      note: '사용자가 실행 기록을 정정함',
    };
    return this.appendRecord(state, goal, log, now);
  });

  private appendRecord(state: State, goal: Goal, log: Execution, now: number, clearSession = false): Commit {
    const updated = { ...state, logs: [...state.logs, log], session: clearSession ? null : state.session };
    const baseline = calculatedXp(state, goal, log.date);
    const difference = calculatedXp(updated, goal, log.date) - baseline;
    const balance = state.xp.reduce((total, row) => total + row.amount, 0);
    const amount = log.reversesId ? Math.max(-balance, difference) : Math.max(0, difference);
    const xp = amount !== 0 ? { eventId: log.id, amount, createdAt: now } : undefined;
    if (xp) updated.xp = [...updated.xp, xp];
    return { ...rollover(updated, now, true, log.skipReason ? '미실행 반영' : '실행 기록 반영'), log, xp };
  }

  archive = (reflection: string) => this.update((state) => {
    const goal = state.goal;
    if (!goal || state.session || goalProgress(goal.tasks, quantities(effectiveLogs(state))) < 1) {
      throw new Error('실행을 종료하고 목표를 완료한 뒤 보관할 수 있어요.');
    }
    return { state: {
      ...state, goal: null, lastRollover: undefined,
      archived: [...state.archived, { goal, reflection }],
    } };
  });
}

export const planner = new PlannerStore();
