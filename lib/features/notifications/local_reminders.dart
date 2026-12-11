import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:schedule_engine/schedule_engine.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../planning/application/planner.dart';

final remindersProvider = Provider((ref) => LocalReminders());

final class LocalReminders {
  final _plugin = FlutterLocalNotificationsPlugin();
  Future<void>? _initializing;
  Future<void> _queue = Future.value();
  static const _firstId = 31000;
  static const _details = NotificationDetails(
    android: AndroidNotificationDetails('plan_mate_reminders', '계획 메이트 알림'),
    iOS: DarwinNotificationDetails(),
  );

  Future<void> _initialize() async {
    tz_data.initializeTimeZones();
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_plan_notification'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
    );
  }

  Future<bool> requestPermission() async {
    await (_initializing ??= _initialize());
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android != null)
      return await android.requestNotificationsPermission() ?? false;
    final ios = _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    return await ios?.requestPermissions(alert: true, sound: true) ?? false;
  }

  Future<void> refresh(PlannerState state, DateTime instant) {
    final next = _queue.then((_) => _refresh(state, instant));
    _queue = next.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return next;
  }

  Future<void> _refresh(PlannerState state, DateTime instant) async {
    if (state.reminderMinutes < 0 && _initializing == null) return;
    await (_initializing ??= _initialize());
    final pending = await _plugin.pendingNotificationRequests();
    for (final item in pending.where(
      (item) => item.id >= _firstId && item.id < _firstId + 20,
    )) {
      await _plugin.cancel(id: item.id);
    }

    final goal = state.goal;
    if (state.reminderMinutes < 0 ||
        goal == null ||
        goal.paused ||
        goalProgress(goal.tasks.map((task) => task.engine), state.quantities) >=
            1) {
      return;
    }
    final location = tz.getLocation('Asia/Seoul');
    final now = tz.TZDateTime.from(instant, location);
    final today = LogicalDate.seoul(instant, dayStartMinutes: state.dayStart);
    final completedToday = state.effectiveLogs.where(
      (log) => log.date == today && log.quantity > 0,
    );
    final completedByTask = <String, double>{};
    for (final item in completedToday) {
      completedByTask.update(
        item.taskId,
        (quantity) => quantity + item.quantity,
        ifAbsent: () => item.quantity,
      );
    }

    Future<void> schedule(
      int id,
      LogicalDate date,
      String title,
      String body,
    ) async {
      var minute = state.reminderMinutes;
      final inQuiet = state.quietStart < state.quietEnd
          ? minute >= state.quietStart && minute < state.quietEnd
          : state.quietStart != state.quietEnd &&
                (minute >= state.quietStart || minute < state.quietEnd);
      if (inQuiet) minute = state.quietEnd;
      final calendarDate = DateTime.parse('$date');
      final when = tz.TZDateTime(
        location,
        calendarDate.year,
        calendarDate.month,
        calendarDate.day + (minute < state.dayStart ? 1 : 0),
        minute ~/ 60,
        minute % 60,
      );
      if (!when.isAfter(now)) return;
      await _plugin.zonedSchedule(
        id: id,
        title: title,
        body: body,
        scheduledDate: when,
        notificationDetails: _details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }

    final requiredIds = goal.tasks
        .where((task) => task.engine.priority == TaskPriority.required)
        .map((task) => task.engine.id)
        .toSet();
    for (var offset = 0; offset < 14; offset++) {
      final day = today.addDays(offset);
      final unfinished = state
          .blocksOn(day)
          .any(
            (block) =>
                requiredIds.contains(block.taskId) &&
                (offset != 0 ||
                    (completedByTask[block.taskId] ?? 0) < block.quantity),
          );
      if (unfinished)
        await schedule(_firstId + offset, day, '오늘의 미션', goal.title);
    }
    for (final (index, days) in [14, 7, 3, 1].indexed) {
      final day = goal.deadline.addDays(-days);
      if (day.compareTo(today) < 0) continue;
      await schedule(_firstId + 14 + index, day, '마감일까지 $days일', goal.title);
    }
    if (state.pending != null) {
      await schedule(_firstId + 18, today, '계획을 다시 확인해 보세요', goal.title);
    }
  }
}
