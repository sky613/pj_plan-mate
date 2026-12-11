import { Platform } from 'react-native';
import { blocksOn, currentVersions, effectiveLogs, quantities } from './store';
import { addDays, goalProgress, logicalDate, timeOn } from '../domain/engine';
import type { State } from '../domain/model';

const channelId = 'plan-mate-reminders';
const owner = 'plan-mate-local';
let revision = 0;
let queue = Promise.resolve();

async function notifications() {
  const api = await import('expo-notifications');
  api.setNotificationHandler({
    handleNotification: async () => ({
      shouldShowBanner: true, shouldShowList: true, shouldPlaySound: true, shouldSetBadge: false,
    }),
  });
  return api;
}

export async function requestReminders() {
  const api = await notifications();
  if (Platform.OS === 'android') {
    await api.setNotificationChannelAsync(channelId, { name: '계획 메이트 알림', importance: api.AndroidImportance.DEFAULT });
  }
  const current = await api.getPermissionsAsync();
  if (current.granted) return true;
  if (!current.canAskAgain) return false;
  return (await api.requestPermissionsAsync()).granted;
}

export function refreshReminders(state: State, disabledPreviously = false): Promise<void> {
  const request = ++revision;
  const next = queue.then(async () => {
    if (request !== revision || (state.reminderMinutes === null && !disabledPreviously)) return;
    const api = await notifications();
    const pending = await api.getAllScheduledNotificationsAsync();
    for (const item of pending) {
      if (item.content.data?.owner === owner) await api.cancelScheduledNotificationAsync(item.identifier);
    }
    const goal = state.goal;
    if (!goal || goal.paused || state.reminderMinutes === null) return;
    const logs = effectiveLogs(state);
    if (goalProgress(goal.tasks, quantities(logs)) >= 1) return;
    const now = Date.now();
    const today = logicalDate(now, state.dayStart);
    let minutes = state.reminderMinutes;
    const quiet = state.quietStart < state.quietEnd
      ? minutes >= state.quietStart && minutes < state.quietEnd
      : state.quietStart !== state.quietEnd && (minutes >= state.quietStart || minutes < state.quietEnd);
    if (quiet) minutes = state.quietEnd;
    const required = new Set(goal.tasks.filter((task) => task.priority === 'required').map((task) => task.id));
    async function add(date: string, title: string) {
      const target = timeOn(date, minutes, state.dayStart);
      if (request !== revision || target <= now) return;
      await api.scheduleNotificationAsync({
        content: { title, body: goal?.title, data: { owner } },
        trigger: { type: api.SchedulableTriggerInputTypes.DATE, date: target,
          channelId, delivery: 'bestEffort' },
      });
    }
    const todayQuantities = quantities(logs.filter((item) => item.date === today));
    for (let offset = 0; offset < 14; offset++) {
      const date = addDays(today, offset);
      if (blocksOn(state, date).some((block) =>
        required.has(block.taskId) && (offset !== 0 || (todayQuantities.get(block.taskId) ?? 0) < block.quantity))) {
        await add(date, '오늘의 미션');
      }
    }
    for (const days of [14, 7, 3, 1]) {
      const date = addDays(goal.deadline, -days);
      if (date >= today) await add(date, '마감일까지 ' + days + '일');
    }
    if (currentVersions(state).some((version) => version.status === 'pending')) {
      await add(today, '계획을 다시 확인해 보세요');
    }
  });
  queue = next.catch(() => undefined);
  return next;
}
