export type LogicalDate = string;
export type Priority = 'required' | 'optional';
export type GoalStatus = 'normal' | 'caution' | 'atRisk' | 'overdue' | 'completed';
export type Unit = 'minutes' | 'count' | 'pages' | 'checklist';
export type RecoveryKind = 'availability' | 'omitOptional' | 'reduceScope' | 'deadline' | 'pause';

export interface Task {
  id: string;
  title: string;
  estimatedMinutes: number;
  targetQuantity: number;
  priority: Priority;
  splittable: boolean;
  sortOrder: number;
  dependsOn: string[];
  unit: Unit;
}

export interface Calendar {
  weekly: Record<number, number>;
  exceptions: Record<LogicalDate, number>;
}

export interface ScheduleInput {
  today: LogicalDate;
  startDate: LogicalDate;
  deadline: LogicalDate;
  tasks: Task[];
  quantities: Map<string, number>;
  calendar: Calendar;
  todayUsedMinutes: number;
  todaySkipped: Set<string>;
  minBlockMinutes: number;
}

export interface Block {
  date: LogicalDate;
  taskId: string;
  minutes: number;
  quantity: number;
}

export interface Schedule {
  blocks: Block[];
  requiredRemaining: number;
  optionalRemaining: number;
  available: number;
  unplacedRequired: number;
  unplacedOptional: number;
  loadRate: number | null;
  status: GoalStatus;
}

const dayMs = 86_400_000;
const minuteMs = 60_000;
export const seoulOffset = 540;

export function logicalDate(now: number, dayStart = 240): LogicalDate {
  return new Date(now + (seoulOffset - dayStart) * minuteMs).toISOString().slice(0, 10);
}

function dateMs(date: LogicalDate): number {
  return Date.parse(date + 'T00:00:00.000Z');
}

export function isLogicalDate(date: string): boolean {
  if (!/^20\d{2}-\d{2}-\d{2}$/.test(date) && !/^2100-\d{2}-\d{2}$/.test(date)) {
    return false;
  }
  const time = dateMs(date);
  return Number.isFinite(time) && new Date(time).toISOString().slice(0, 10) === date;
}

export function addDays(date: LogicalDate, days: number): LogicalDate {
  return new Date(dateMs(date) + days * dayMs).toISOString().slice(0, 10);
}

export function daysBetween(start: LogicalDate, end: LogicalDate): number {
  return (dateMs(end) - dateMs(start)) / dayMs;
}

export function weekday(date: LogicalDate): number {
  return new Date(dateMs(date)).getUTCDay() || 7;
}

export function timeOn(date: LogicalDate, minutes: number, dayStart: number): number {
  const offset = minutes < dayStart ? dayMs : 0;
  return dateMs(date) + offset + (minutes - seoulOffset) * minuteMs;
}

export function minutesOn(calendar: Calendar, date: LogicalDate): number {
  return calendar.exceptions[date] ?? calendar.weekly[weekday(date)] ?? 0;
}

export function completion(task: Task, quantity: number): number {
  return task.targetQuantity === 0 ? 1 : Math.min(1, Math.max(0, quantity / task.targetQuantity));
}

export function goalProgress(tasks: Task[], quantities: Map<string, number>): number {
  let total = 0;
  let finished = 0;
  for (const task of tasks) {
    if (task.priority !== 'required') continue;
    total += task.estimatedMinutes;
    finished += task.estimatedMinutes * completion(task, quantities.get(task.id) ?? 0);
  }
  return total === 0 ? 1 : finished / total;
}

const compareIds = (first: string, second: string) => first < second ? -1 : Number(first !== second);
export const statusRank: Record<GoalStatus, number> = {
  completed: -1, normal: 0, caution: 1, atRisk: 2, overdue: 3,
};

export function schedule(input: ScheduleInput): Schedule {
  if (!isLogicalDate(input.today) || !isLogicalDate(input.startDate) || !isLogicalDate(input.deadline) ||
      !Number.isSafeInteger(input.minBlockMinutes) || input.minBlockMinutes <= 0) {
    throw new Error('일정 기준일과 최소 실행 단위를 확인해 주세요.');
  }
  const sorted = [...input.tasks].sort((a, b) => a.sortOrder - b.sortOrder || compareIds(a.id, b.id));
  const byId = new Map(sorted.map((task) => [task.id, task]));
  if (byId.size !== sorted.length) throw new Error('중복된 작업 ID가 있습니다.');
  const visiting = new Set<string>();
  const visited = new Set<string>();
  function visit(id: string) {
    if (visited.has(id)) return;
    if (visiting.has(id)) throw new Error('작업에 순환 의존 관계가 있습니다.');
    const task = byId.get(id);
    if (!task) throw new Error('존재하지 않는 선행 작업이 있습니다.');
    if (!Number.isSafeInteger(task.estimatedMinutes) || task.estimatedMinutes < 0 ||
        !Number.isFinite(task.targetQuantity) || task.targetQuantity < 0 ||
        (task.estimatedMinutes > 0 && task.targetQuantity === 0) ||
        !Number.isFinite(input.quantities.get(id) ?? 0)) {
      throw new Error('작업의 예상 시간과 완료 수량을 확인해 주세요.');
    }
    visiting.add(id);
    task.dependsOn.forEach(visit);
    visiting.delete(id);
    visited.add(id);
  }
  sorted.forEach((task) => visit(task.id));

  const requiredPath = new Set<string>();
  function requireTask(task: Task) {
    if (requiredPath.has(task.id)) return;
    requiredPath.add(task.id);
    for (const parent of task.dependsOn) {
      const dependency = byId.get(parent);
      if (dependency) requireTask(dependency);
    }
  }

  const work = new Map<string, { minutes: number; remainingQuantity: number; finishedOn?: LogicalDate }>();
  let requiredRemaining = 0;
  let optionalRemaining = 0;
  for (const task of sorted) {
    const left = 1 - completion(task, input.quantities.get(task.id) ?? 0);
    const minutes = Math.ceil(task.estimatedMinutes * left - 1e-9) || 0;
    work.set(task.id, { minutes, remainingQuantity: task.targetQuantity * left });
    if (task.priority === 'required') {
      requiredRemaining += minutes;
      if (minutes > 0) requireTask(task);
    } else {
      optionalRemaining += minutes;
    }
  }

  const capacity = new Map<LogicalDate, number>();
  let available = 0;
  const start = input.today > input.startDate ? input.today : input.startDate;
  for (let date = start; date <= input.deadline; date = addDays(date, 1)) {
    const minutes = Math.max(0, minutesOn(input.calendar, date) - (date === input.today ? input.todayUsedMinutes : 0));
    capacity.set(date, minutes);
    available += minutes;
  }

  const blocks: Block[] = [];
  function allocate(tasks: Task[]) {
    for (const [date, dayCapacity] of capacity) {
      let remainingDay = dayCapacity;
      for (const task of tasks) {
        if (remainingDay === 0) break;
        if (date === input.today && input.todaySkipped.has(task.id)) continue;
        const remaining = work.get(task.id);
        if (!remaining?.minutes || !task.dependsOn.every((id) => {
          const dependency = work.get(id);
          return dependency?.minutes === 0 && (!dependency.finishedOn || dependency.finishedOn < date);
        })) continue;

        let minutes = remaining.minutes;
        if (minutes > remainingDay) {
          if (!task.splittable) continue;
          minutes = Math.min(remainingDay, minutes - input.minBlockMinutes);
          if (minutes < input.minBlockMinutes) continue;
        }

        const quantity = remaining.remainingQuantity * minutes / remaining.minutes;
        blocks.push({ date, taskId: task.id, minutes, quantity });
        remaining.minutes -= minutes;
        remaining.remainingQuantity -= quantity;
        remainingDay -= minutes;
        if (remaining.minutes === 0) remaining.finishedOn = date;
      }
      capacity.set(date, remainingDay);
    }
  }
  allocate(sorted.filter((task) => requiredPath.has(task.id)));
  allocate(sorted.filter((task) => !requiredPath.has(task.id)));

  blocks.sort((a, b) => {
    const date = compareIds(a.date, b.date);
    const left = byId.get(a.taskId);
    const right = byId.get(b.taskId);
    return date || Number(left?.priority === 'optional') - Number(right?.priority === 'optional') ||
      (left?.sortOrder ?? 0) - (right?.sortOrder ?? 0) || compareIds(a.taskId, b.taskId);
  });

  let unplacedRequired = 0;
  let unplacedOptional = 0;
  for (const task of sorted) {
    const remaining = work.get(task.id)?.minutes ?? 0;
    if (task.priority === 'required') unplacedRequired += remaining;
    else unplacedOptional += remaining;
  }
  const loadRate = available === 0 ? null : requiredRemaining / available * 100;
  let status: GoalStatus = 'normal';
  if (requiredRemaining === 0) status = 'completed';
  else if (input.today > input.deadline) status = 'overdue';
  else if (available === 0 || unplacedRequired > 0 || (loadRate ?? 0) > 100) status = 'atRisk';
  else if ((loadRate ?? 0) > 80) status = 'caution';
  return { blocks, requiredRemaining, optionalRemaining, available, unplacedRequired, unplacedOptional, loadRate, status };
}

function without(tasks: Task[], shouldRemove: (task: Task) => boolean): Task[] {
  const removed = new Set(tasks.filter(shouldRemove).map((task) => task.id));
  return tasks.filter((task) => !removed.has(task.id)).map((task) => ({
    ...task, dependsOn: task.dependsOn.filter((id) => !removed.has(id)),
  }));
}

function addCapacity<Key extends string | number>(values: Record<Key, number>): Record<Key, number> {
  const next = { ...values };
  for (const key of Object.keys(next) as Key[]) {
    if (next[key] > 0) next[key] = Math.min(1440, next[key] + 30);
  }
  return next;
}

export function recoveries(input: ScheduleInput, excluded: Set<string>) {
  const alternatives: { kind: RecoveryKind; input: ScheduleInput }[] = [];
  if (Object.values(input.calendar.weekly).some((minutes) => minutes > 0 && minutes < 1440) ||
      Object.values(input.calendar.exceptions).some((minutes) => minutes > 0 && minutes < 1440)) {
    alternatives.push({ kind: 'availability', input: {
      ...input, calendar: { weekly: addCapacity(input.calendar.weekly), exceptions: addCapacity(input.calendar.exceptions) },
    } });
  }
  if (input.tasks.some((task) => task.priority === 'optional')) {
    alternatives.push({ kind: 'omitOptional', input: { ...input, tasks: without(input.tasks, (task) => task.priority === 'optional') } });
  }
  if (input.tasks.some((task) => task.priority === 'required' && excluded.has(task.id))) {
    alternatives.push({ kind: 'reduceScope', input: {
      ...input, tasks: without(input.tasks, (task) => task.priority === 'required' && excluded.has(task.id)),
    } });
  }
  const deadline = addDays(input.deadline, 7);
  if (isLogicalDate(deadline)) alternatives.push({ kind: 'deadline', input: { ...input, deadline } });
  alternatives.push({ kind: 'pause', input: { ...input, calendar: { weekly: {}, exceptions: {} } } });
  return alternatives.map((option) => ({ ...option, plan: schedule(option.input) }));
}
