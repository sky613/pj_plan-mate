import type { Calendar, LogicalDate, Schedule, Task } from './engine';

export interface Goal {
  id: string;
  title: string;
  category: string;
  criteria: string;
  description: string;
  startDate: LogicalDate;
  deadline: LogicalDate;
  calendar: Calendar;
  tasks: Task[];
  paused: boolean;
}

export type Mode = 'normal' | 'light' | 'minimum';
export type SkipReason = 'noTime' | 'tired' | 'tooHard' | 'tookLonger' | 'otherSchedule' | 'other';
export type VersionStatus = 'pending' | 'active' | 'superseded' | 'rejected';

export interface Session {
  id: string;
  taskId: string;
  startedAt: number;
  pausedAt?: number;
  pausedTotal: number;
  targetMinutes: number;
  mode: Mode;
}

export interface Execution {
  id: string;
  goalId: string;
  taskId: string;
  date: LogicalDate;
  startedAt: number;
  endedAt: number;
  minutes: number;
  quantity: number;
  note: string;
  sessionId?: string;
  dailyXpLimit?: number;
  reversesId?: string;
  skipReason?: SkipReason;
  mode: Mode;
}

export interface Version {
  id: string;
  goalId: string;
  number: number;
  baseId?: string;
  effectiveFrom: LogicalDate;
  createdAt: number;
  status: VersionStatus;
  reason: string;
  recovery: boolean;
  plan: Schedule;
}

export interface XpTransaction {
  eventId: string;
  amount: number;
  createdAt: number;
}

export interface SavedState {
  goal: Goal | null;
  archived: { goal: Goal; reflection: string }[];
  taskHistory: Record<string, string>;
  session: Session | null;
  onboarded: boolean;
  dayStart: number;
  reminderMinutes: number | null;
  quietStart: number;
  quietEnd: number;
  lastRollover?: LogicalDate;
}

export interface State extends SavedState {
  logs: Execution[];
  versions: Version[];
  xp: XpTransaction[];
}

export const initialState: SavedState = {
  goal: null, archived: [], taskHistory: {}, session: null, onboarded: false,
  dayStart: 240, reminderMinutes: null, quietStart: 1320, quietEnd: 480,
};

export const skipLabels: Record<SkipReason, string> = {
  noTime: '시간이 부족했어요', tired: '피곤했어요', tooHard: '작업이 어려웠어요',
  tookLonger: '다른 작업이 길어졌어요', otherSchedule: '다른 일정이 생겼어요', other: '기타',
};
