import 'package:schedule_engine/schedule_engine.dart';

enum CompletionUnit { minutes, count, pages, checklist }

enum ExecutionMode { normal, light, minimum }

enum SkipReason { noTime, tired, tooHard, tookLonger, otherSchedule, other }

enum VersionStatus { pending, active, superseded, rejected }

LogicalDate readDate(Object? value) => LogicalDate.parse(value! as String);

final class GoalTask {
  const GoalTask({
    required this.engine,
    required this.title,
    required this.unit,
  });

  final EngineTask engine;
  final String title;
  final CompletionUnit unit;

  factory GoalTask.fromJson(Map<String, dynamic> json) => GoalTask(
    engine: EngineTask(
      id: json['id'] as String,
      estimatedMinutes: json['estimated_minutes'] as int,
      targetQuantity: (json['target_quantity'] as num).toDouble(),
      priority: TaskPriority.values.byName(json['priority'] as String),
      splittable: json['splittable'] as bool,
      sortOrder: json['sort_order'] as int,
      dependsOn: List<String>.from(json['dependencies'] as List),
    ),
    title: json['title'] as String,
    unit: CompletionUnit.values.byName(json['completion_unit'] as String),
  );

  Map<String, Object?> toJson() => {
    'id': engine.id,
    'title': title,
    'completion_unit': unit.name,
    'estimated_minutes': engine.estimatedMinutes,
    'target_quantity': engine.targetQuantity,
    'priority': engine.priority.name,
    'splittable': engine.splittable,
    'sort_order': engine.sortOrder,
    'dependencies': engine.dependsOn,
  };
}

final class Goal {
  const Goal({
    required this.id,
    required this.title,
    required this.category,
    required this.criteria,
    required this.startDate,
    required this.deadline,
    required this.tasks,
    required this.calendar,
    this.description = '',
    this.paused = false,
  });

  final String id;
  final String title;
  final String category;
  final String criteria;
  final String description;
  final LogicalDate startDate;
  final LogicalDate deadline;
  final List<GoalTask> tasks;
  final AvailabilityCalendar calendar;
  final bool paused;

  Goal copyWith({
    LogicalDate? deadline,
    List<GoalTask>? tasks,
    AvailabilityCalendar? calendar,
    bool? paused,
  }) => Goal(
    id: id,
    title: title,
    category: category,
    criteria: criteria,
    description: description,
    startDate: startDate,
    deadline: deadline ?? this.deadline,
    tasks: tasks ?? this.tasks,
    calendar: calendar ?? this.calendar,
    paused: paused ?? this.paused,
  );

  factory Goal.fromJson(Map<String, dynamic> json) => Goal(
    id: json['id'] as String,
    title: json['title'] as String,
    category: json['category'] as String,
    criteria: json['completion_criteria'] as String,
    description: json['description'] as String,
    startDate: readDate(json['start_date']),
    deadline: readDate(json['deadline']),
    tasks: (json['tasks'] as List)
        .map((row) => GoalTask.fromJson(row as Map<String, dynamic>))
        .toList(),
    calendar: AvailabilityCalendar(
      weekly: (json['weekly'] as Map<String, dynamic>).map(
        (day, value) => MapEntry(int.parse(day), value as int),
      ),
      exceptions: (json['exceptions'] as Map<String, dynamic>).map(
        (day, value) => MapEntry(LogicalDate.parse(day), value as int),
      ),
    ),
    paused: json['paused'] as bool,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'category': category,
    'completion_criteria': criteria,
    'description': description,
    'start_date': '$startDate',
    'deadline': '$deadline',
    'tasks': tasks.map((task) => task.toJson()).toList(),
    'weekly': calendar.weekly.map((day, minutes) => MapEntry('$day', minutes)),
    'exceptions': calendar.exceptions.map(
      (day, minutes) => MapEntry('$day', minutes),
    ),
    'paused': paused,
  };
}

final class ExecutionRecord {
  const ExecutionRecord({
    required this.id,
    required this.goalId,
    required this.taskId,
    required this.date,
    required this.startedAt,
    required this.endedAt,
    required this.actualMinutes,
    required this.quantity,
    this.sessionId,
    this.dailyXpLimit,
    this.reversesId,
    this.skipReason,
    this.note = '',
    this.mode = ExecutionMode.normal,
  });

  final String id;
  final String goalId;
  final String taskId;
  final LogicalDate date;
  final DateTime startedAt;
  final DateTime endedAt;
  final int actualMinutes;
  final double quantity;
  final String? sessionId;
  final int? dailyXpLimit;
  final String? reversesId;
  final SkipReason? skipReason;
  final String note;
  final ExecutionMode mode;

  factory ExecutionRecord.fromJson(Map<String, dynamic> json) =>
      ExecutionRecord(
        id: json['id'] as String,
        goalId: json['goal_id'] as String,
        taskId: json['task_id'] as String,
        date: readDate(json['logical_date']),
        startedAt: DateTime.parse(json['started_at'] as String),
        endedAt: DateTime.parse(json['ended_at'] as String),
        actualMinutes: json['actual_minutes'] as int,
        quantity: (json['completed_quantity'] as num).toDouble(),
        sessionId: json['focus_session_id'] as String?,
    dailyXpLimit: json['daily_xp_limit'] as int?,
        reversesId: json['reverses_log_id'] as String?,
        skipReason: json['skip_reason'] == null
            ? null
            : SkipReason.values.byName(json['skip_reason'] as String),
        note: json['note'] as String,
        mode: ExecutionMode.values.byName(json['execution_mode'] as String),
      );

  Map<String, Object?> toJson() => {
    'id': id,
    'client_event_id': id,
    'goal_id': goalId,
    'task_id': taskId,
    'logical_date': '$date',
    'started_at': startedAt.toUtc().toIso8601String(),
    'ended_at': endedAt.toUtc().toIso8601String(),
    'actual_minutes': actualMinutes,
    'completed_quantity': quantity,
    'focus_session_id': sessionId,
    'daily_xp_limit': dailyXpLimit,
    'reverses_log_id': reversesId,
    'skip_reason': skipReason?.name,
    'note': note,
    'execution_mode': mode.name,
  };
}

final class FocusSession {
  const FocusSession({
    required this.id,
    required this.taskId,
    required this.startedAt,
    required this.targetMinutes,
    required this.mode,
    this.pausedTotal = Duration.zero,
    this.pausedAt,
  });

  final String id;
  final String taskId;
  final DateTime startedAt;
  final int targetMinutes;
  final ExecutionMode mode;
  final Duration pausedTotal;
  final DateTime? pausedAt;

  Duration elapsedAt(DateTime now) {
    final elapsed = (pausedAt ?? now).difference(startedAt) - pausedTotal;
    return elapsed.isNegative ? Duration.zero : elapsed;
  }

  FocusSession togglePause(DateTime now) => FocusSession(
    id: id,
    taskId: taskId,
    startedAt: startedAt,
    targetMinutes: targetMinutes,
    mode: mode,
    pausedAt: pausedAt == null ? now : null,
    pausedTotal:
        pausedTotal +
        (pausedAt == null || now.isBefore(pausedAt!)
            ? Duration.zero
            : now.difference(pausedAt!)),
  );

  factory FocusSession.fromJson(Map<String, dynamic> json) => FocusSession(
    id: json['id'] as String,
    taskId: json['task_id'] as String,
    startedAt: DateTime.parse(json['started_at'] as String),
    targetMinutes: json['target_minutes'] as int,
    mode: ExecutionMode.values.byName(json['mode'] as String),
    pausedTotal: Duration(milliseconds: json['paused_total_ms'] as int),
    pausedAt: DateTime.tryParse(json['paused_at'] as String? ?? ''),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'task_id': taskId,
    'started_at': startedAt.toUtc().toIso8601String(),
    'target_minutes': targetMinutes,
    'mode': mode.name,
    'paused_total_ms': pausedTotal.inMilliseconds,
    'paused_at': pausedAt?.toUtc().toIso8601String(),
  };
}

final class PlanVersion {
  const PlanVersion({
    required this.id,
    required this.goalId,
    required this.number,
    required this.baseId,
    required this.effectiveFrom,
    required this.status,
    required this.plan,
    required this.reason,
    required this.createdAt,
    this.recovery = false,
  });

  final String id;
  final String goalId;
  final int number;
  final String? baseId;
  final LogicalDate effectiveFrom;
  final VersionStatus status;
  final SchedulePlan plan;
  final String reason;
  final DateTime createdAt;
  final bool recovery;

  PlanVersion withStatus(VersionStatus value) => PlanVersion(
    id: id,
    goalId: goalId,
    number: number,
    baseId: baseId,
    effectiveFrom: effectiveFrom,
    status: value,
    plan: plan,
    reason: reason,
    createdAt: createdAt,
    recovery: recovery,
  );

  factory PlanVersion.fromJson(Map<String, dynamic> json) => PlanVersion(
    id: json['id'] as String,
    goalId: json['goal_id'] as String,
    number: json['version_number'] as int,
    baseId: json['base_version_id'] as String?,
    effectiveFrom: readDate(json['effective_from']),
    status: VersionStatus.values.byName(json['status'] as String),
    reason: json['reason'] as String,
    createdAt: DateTime.parse(json['created_at'] as String),
    recovery: json['recovery'] as bool,
    plan: SchedulePlan(
      blocks: [
        for (final row in json['blocks'] as List)
          PlannedBlock(
            readDate(row['date']),
            row['task_id'] as String,
            row['minutes'] as int,
            (row['quantity'] as num).toDouble(),
          ),
      ],
      requiredRemainingMinutes: json['required_remaining'] as int,
      optionalRemainingMinutes: json['optional_remaining'] as int,
      totalAvailableMinutes: json['available'] as int,
      unplacedRequiredMinutes: json['unplaced_required'] as int,
      unplacedOptionalMinutes: json['unplaced_optional'] as int,
      loadRate: (json['load_rate'] as num?)?.toDouble(),
      status: GoalStatus.values.byName(json['goal_status'] as String),
      warnings: (json['warnings'] as List)
          .map((value) => EngineWarning.values.byName(value as String))
          .toList(),
    ),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'goal_id': goalId,
    'version_number': number,
    'base_version_id': baseId,
    'effective_from': '$effectiveFrom',
    'status': status.name,
    'reason': reason,
    'created_at': createdAt.toUtc().toIso8601String(),
    'recovery': recovery,
    'blocks': [
      for (final block in plan.blocks)
        {
          'date': '${block.date}',
          'task_id': block.taskId,
          'minutes': block.minutes,
          'quantity': block.quantity,
        },
    ],
    'required_remaining': plan.requiredRemainingMinutes,
    'optional_remaining': plan.optionalRemainingMinutes,
    'available': plan.totalAvailableMinutes,
    'unplaced_required': plan.unplacedRequiredMinutes,
    'unplaced_optional': plan.unplacedOptionalMinutes,
    'load_rate': plan.loadRate,
    'goal_status': plan.status.name,
    'warnings': plan.warnings.map((warning) => warning.name).toList(),
  };
}
