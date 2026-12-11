import 'dart:math' as math;

final class LogicalDate implements Comparable<LogicalDate> {
  LogicalDate(int year, int month, int day)
    : _date = DateTime.utc(year, month, day);

  factory LogicalDate.parse(String value) {
    final date = DateTime.parse(value);
    return LogicalDate(date.year, date.month, date.day);
  }

  factory LogicalDate.seoul(DateTime instant, {int dayStartMinutes = 240}) {
    final local = instant.toUtc().add(Duration(minutes: 540 - dayStartMinutes));
    return LogicalDate(local.year, local.month, local.day);
  }

  final DateTime _date;
  int get weekday => _date.weekday;
  int daysUntil(LogicalDate other) => other._date.difference(_date).inDays;
  LogicalDate addDays(int days) =>
      LogicalDate(_date.year, _date.month, _date.day + days);
  @override
  int compareTo(LogicalDate other) => _date.compareTo(other._date);
  @override
  bool operator ==(Object other) =>
      other is LogicalDate && _date == other._date;
  @override
  int get hashCode => _date.hashCode;
  @override
  String toString() => _date.toIso8601String().split('T').first;
}

abstract interface class Clock {
  DateTime now();
}

enum TaskPriority { required, optional }

enum GoalStatus { normal, caution, atRisk, overdue, completed }

enum EngineWarning { noCapacity, requiredUnplaced, optionalUnplaced }

final class CyclicDependencyError implements Exception {
  const CyclicDependencyError(this.taskId);
  final String taskId;
  @override
  String toString() => 'CyclicDependencyError: $taskId';
}

final class EngineTask {
  const EngineTask({
    required this.id,
    required this.estimatedMinutes,
    required this.targetQuantity,
    this.priority = TaskPriority.required,
    this.splittable = true,
    this.sortOrder = 0,
    this.dependsOn = const [],
  });

  final String id;
  final int estimatedMinutes;
  final double targetQuantity;
  final TaskPriority priority;
  final bool splittable;
  final int sortOrder;
  final List<String> dependsOn;
}

final class AvailabilityCalendar {
  const AvailabilityCalendar({
    this.weekly = const {},
    this.exceptions = const {},
  });
  final Map<int, int> weekly;
  final Map<LogicalDate, int> exceptions;

  int minutesOn(LogicalDate date) =>
      math.max(0, exceptions[date] ?? weekly[date.weekday] ?? 0);

  AvailabilityCalendar withExtraMinutes(int minutes) => AvailabilityCalendar(
    weekly: {
      for (final entry in weekly.entries)
        entry.key: entry.value > 0 ? math.min(1440, entry.value + minutes) : 0,
    },
    exceptions: {
      for (final entry in exceptions.entries)
        entry.key: entry.value > 0 ? math.min(1440, entry.value + minutes) : 0,
    },
  );
}

final class StatusThresholds {
  const StatusThresholds({this.caution = 80, this.atRisk = 100});
  final double caution;
  final double atRisk;
}

final class ScheduleInput {
  const ScheduleInput({
    required this.today,
    required this.startDate,
    required this.deadline,
    required this.tasks,
    required this.completedQuantity,
    required this.availability,
    this.todayUsedMinutes = 0,
    this.todaySkippedTaskIds = const {},
    this.minBlockMinutes = 15,
    this.thresholds = const StatusThresholds(),
  });

  final LogicalDate today;
  final LogicalDate startDate;
  final LogicalDate deadline;
  final List<EngineTask> tasks;
  final Map<String, double> completedQuantity;
  final AvailabilityCalendar availability;
  final int todayUsedMinutes;
  final Set<String> todaySkippedTaskIds;
  final int minBlockMinutes;
  final StatusThresholds thresholds;

  ScheduleInput copyWith({
    List<EngineTask>? tasks,
    LogicalDate? deadline,
    AvailabilityCalendar? availability,
  }) => ScheduleInput(
    today: today,
    startDate: startDate,
    deadline: deadline ?? this.deadline,
    tasks: tasks ?? this.tasks,
    completedQuantity: completedQuantity,
    availability: availability ?? this.availability,
    todayUsedMinutes: todayUsedMinutes,
    todaySkippedTaskIds: todaySkippedTaskIds,
    minBlockMinutes: minBlockMinutes,
    thresholds: thresholds,
  );
}

final class PlannedBlock {
  const PlannedBlock(this.date, this.taskId, this.minutes, this.quantity);
  final LogicalDate date;
  final String taskId;
  final int minutes;
  final double quantity;
}

final class SchedulePlan {
  const SchedulePlan({
    required this.blocks,
    required this.requiredRemainingMinutes,
    required this.optionalRemainingMinutes,
    required this.totalAvailableMinutes,
    required this.unplacedRequiredMinutes,
    required this.unplacedOptionalMinutes,
    required this.loadRate,
    required this.status,
    required this.warnings,
  });

  final List<PlannedBlock> blocks;
  final int requiredRemainingMinutes;
  final int optionalRemainingMinutes;
  final int totalAvailableMinutes;
  final int unplacedRequiredMinutes;
  final int unplacedOptionalMinutes;
  final double? loadRate;
  final GoalStatus status;
  final List<EngineWarning> warnings;
}

double completionFraction(EngineTask task, double completedQuantity) =>
    task.targetQuantity == 0
    ? 1
    : (completedQuantity / task.targetQuantity).clamp(0.0, 1.0);

double goalProgress(Iterable<EngineTask> tasks, Map<String, double> completed) {
  var total = 0;
  var done = 0.0;
  for (final task in tasks.where(
    (task) => task.priority == TaskPriority.required,
  )) {
    total += task.estimatedMinutes;
    done +=
        completionFraction(task, completed[task.id] ?? 0) *
        task.estimatedMinutes;
  }
  return total == 0 ? 1 : done / total;
}

SchedulePlan buildSchedule(ScheduleInput input) {
  final tasks = [...input.tasks]
    ..sort((a, b) {
      final order = a.sortOrder.compareTo(b.sortOrder);
      return order == 0 ? a.id.compareTo(b.id) : order;
    });
  final byId = {for (final task in tasks) task.id: task};
  if (byId.length != tasks.length || input.minBlockMinutes <= 0) {
    throw ArgumentError('Invalid task IDs or minimum block size');
  }
  final visiting = <String>{};
  final visited = <String>{};
  void visit(EngineTask task) {
    if (visited.contains(task.id)) return;
    if (!visiting.add(task.id)) throw CyclicDependencyError(task.id);
    if (task.estimatedMinutes < 0 ||
        !task.targetQuantity.isFinite ||
        task.targetQuantity < 0 ||
        (task.estimatedMinutes > 0 && task.targetQuantity == 0)) {
      throw ArgumentError('Invalid workload for ${task.id}');
    }
    for (final id in task.dependsOn) {
      final dependency = byId[id];
      if (dependency == null) throw ArgumentError('Unknown dependency: $id');
      visit(dependency);
    }
    visiting.remove(task.id);
    visited.add(task.id);
  }

  for (final task in tasks) {
    visit(task);
  }

  final requiredPath = <String>{};
  void markRequired(EngineTask task) {
    if (!requiredPath.add(task.id)) return;
    for (final dependency in task.dependsOn) {
      markRequired(byId[dependency]!);
    }
  }

  final work = <String, int>{};
  final quantities = <String, double>{};
  for (final task in tasks) {
    final completed = input.completedQuantity[task.id] ?? 0;
    if (!completed.isFinite) {
      throw ArgumentError('Invalid completion for ${task.id}');
    }
    final fraction = completionFraction(task, completed);
    work[task.id] = (task.estimatedMinutes * (1 - fraction) - 1e-9).ceil();
    quantities[task.id] = task.targetQuantity * (1 - fraction);
    if (task.priority == TaskPriority.required && work[task.id]! > 0) {
      markRequired(task);
    }
  }
  int sum(TaskPriority priority) => tasks
      .where((task) => task.priority == priority)
      .fold(0, (sum, task) => sum + work[task.id]!);
  final required = sum(TaskPriority.required);
  final optional = sum(TaskPriority.optional);
  final start = input.today.compareTo(input.startDate) < 0
      ? input.startDate
      : input.today;
  final capacity = <LogicalDate, int>{};
  var totalCapacity = 0;
  for (
    var date = start;
    date.compareTo(input.deadline) <= 0;
    date = date.addDays(1)
  ) {
    final used = date == input.today ? math.max(0, input.todayUsedMinutes) : 0;
    final minutes = math.max(0, input.availability.minutesOn(date) - used);
    capacity[date] = minutes;
    totalCapacity += minutes;
  }

  final blocks = <PlannedBlock>[];
  final finishedOn = <String, LogicalDate>{};
  void allocate(Iterable<EngineTask> candidates) {
    for (final date in capacity.keys.toList()) {
      var available = capacity[date]!;
      for (final task in candidates) {
        if (available == 0) break;
        if (date == input.today && input.todaySkippedTaskIds.contains(task.id)) {
          continue;
        }
        final remaining = work[task.id]!;
        if (remaining == 0 ||
            !task.dependsOn.every((id) {
              final finish = finishedOn[id];
              return finish == null
                  ? work[id] == 0
                  : finish.compareTo(date) < 0;
            })) {
          continue;
        }
        var minutes = remaining;
        if (remaining > available) {
          if (!task.splittable) continue;
          minutes = math.min(available, remaining - input.minBlockMinutes);
          if (minutes < input.minBlockMinutes) continue;
        }

        final quantity = quantities[task.id]! * minutes / remaining;
        blocks.add(PlannedBlock(date, task.id, minutes, quantity));
        work[task.id] = remaining - minutes;
        quantities[task.id] = quantities[task.id]! - quantity;
        if (remaining == minutes) finishedOn[task.id] = date;
        available -= minutes;
      }
      capacity[date] = available;
    }
  }

  allocate(tasks.where((task) => requiredPath.contains(task.id)));
  allocate(tasks.where((task) => !requiredPath.contains(task.id)));
  blocks.sort((a, b) {
    final day = a.date.compareTo(b.date);
    if (day != 0) return day;
    final first = byId[a.taskId]!;
    final second = byId[b.taskId]!;
    final priority = first.priority.index.compareTo(second.priority.index);
    if (priority != 0) return priority;
    final order = first.sortOrder.compareTo(second.sortOrder);
    return order == 0 ? first.id.compareTo(second.id) : order;
  });

  final unplacedRequired = sum(TaskPriority.required);
  final unplacedOptional = sum(TaskPriority.optional);
  final loadRate = totalCapacity == 0 ? null : required / totalCapacity * 100;
  final status = switch ((
    required,
    input.today.compareTo(input.deadline),
    loadRate,
  )) {
    (0, _, _) => GoalStatus.completed,
    (_, > 0, _) => GoalStatus.overdue,
    (_, _, null) => GoalStatus.atRisk,
    (_, _, final double rate)
        when unplacedRequired > 0 || rate > input.thresholds.atRisk =>
      GoalStatus.atRisk,
    (_, _, final double rate) when rate > input.thresholds.caution =>
      GoalStatus.caution,
    _ => GoalStatus.normal,
  };

  return SchedulePlan(
    blocks: List.unmodifiable(blocks),
    requiredRemainingMinutes: required,
    optionalRemainingMinutes: optional,
    totalAvailableMinutes: totalCapacity,
    unplacedRequiredMinutes: unplacedRequired,
    unplacedOptionalMinutes: unplacedOptional,
    loadRate: loadRate,
    status: status,
    warnings: List.unmodifiable([
      if (totalCapacity == 0 && required > 0) EngineWarning.noCapacity,
      if (unplacedRequired > 0) EngineWarning.requiredUnplaced,
      if (unplacedOptional > 0) EngineWarning.optionalUnplaced,
    ]),
  );
}

enum RecoveryKind { availability, omitOptional, reduceScope, deadline, pause }

final class RecoveryOption {
  const RecoveryOption(this.kind, this.input, this.plan);
  final RecoveryKind kind;
  final ScheduleInput input;
  final SchedulePlan plan;
}

List<RecoveryOption> simulateRecovery(
  ScheduleInput input, {
  int addedMinutes = 30,
  int addedDays = 7,
  Set<String> excludedRequired = const {},
}) {
  if (addedMinutes < 0 || addedDays < 0) {
    throw ArgumentError('Recovery increments must be positive');
  }
  ScheduleInput without(bool Function(EngineTask) exclusion) {
    final removed = input.tasks.where(exclusion).map((task) => task.id).toSet();
    return input.copyWith(
      tasks: [
        for (final task in input.tasks)
          if (!removed.contains(task.id))
            EngineTask(
              id: task.id,
              estimatedMinutes: task.estimatedMinutes,
              targetQuantity: task.targetQuantity,
              priority: task.priority,
              splittable: task.splittable,
              sortOrder: task.sortOrder,
              dependsOn: task.dependsOn
                  .where((id) => !removed.contains(id))
                  .toList(),
            ),
      ],
    );
  }

  final variants = <RecoveryKind, ScheduleInput>{
    RecoveryKind.availability: input.copyWith(
      availability: input.availability.withExtraMinutes(addedMinutes),
    ),
    RecoveryKind.omitOptional: without(
      (task) => task.priority == TaskPriority.optional,
    ),
    if (excludedRequired.isNotEmpty)
      RecoveryKind.reduceScope: without(
        (task) =>
            task.priority == TaskPriority.required &&
            excludedRequired.contains(task.id),
      ),
    RecoveryKind.deadline: input.copyWith(
      deadline: input.deadline.addDays(addedDays),
    ),
    RecoveryKind.pause: input.copyWith(
      availability: const AvailabilityCalendar(),
    ),
  };
  return [
    for (final entry in variants.entries)
      RecoveryOption(entry.key, entry.value, buildSchedule(entry.value)),
  ];
}
