import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schedule_engine/schedule_engine.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/local_database.dart';
import '../domain/records.dart';

final databaseProvider = Provider((ref) {
  final database = LocalDatabase();
  ref.onDispose(database.close);
  return database;
});
final clockProvider = Provider<Clock>((ref) => const SystemClock());
final plannerProvider = AsyncNotifierProvider<Planner, PlannerState>(
  Planner.new,
);
const ids = Uuid();

final class SystemClock implements Clock {
  const SystemClock();
  @override
  DateTime now() => DateTime.now();
}

final class PlannerState {
  const PlannerState({
    this.goal,
    this.logs = const [],
    this.versions = const [],
    this.session,
    this.dayStart = 240,
    this.reminderMinutes = -1,
    this.quietStart = 1320,
    this.quietEnd = 480,
    this.onboarded = false,
    this.lastRollover,
    this.reflections = const {},
    this.archived = const [],
    this.xpTransactions = const [],
  });

  final Goal? goal;
  final List<Goal> archived;
  final List<PlanVersion> versions;
  final List<ExecutionRecord> logs;
  final FocusSession? session;
  final int dayStart;
  final int reminderMinutes;
  final int quietStart;
  final int quietEnd;
  final bool onboarded;
  final LogicalDate? lastRollover;
  final Map<String, String> reflections;
  final List<Map<String, Object?>> xpTransactions;

  Iterable<PlanVersion> get goalVersions =>
      versions.where((item) => item.goalId == goal?.id);
  PlanVersion? get active => goalVersions
      .where((item) => item.status == VersionStatus.active)
      .firstOrNull;
  PlanVersion? get pending => goalVersions
      .where((item) => item.status == VersionStatus.pending)
      .lastOrNull;
  int get recoveries => goalVersions.where((item) => item.recovery).length;
  int get freeRecoveryRemaining => math.max(0, 2 - versions.where((item) => item.recovery).length);

  Iterable<ExecutionRecord> get effectiveLogs {
    final reversed = logs
        .map((item) => item.reversesId)
        .whereType<String>()
        .toSet();
    return logs.where(
      (item) =>
          item.goalId == goal?.id &&
          item.reversesId == null &&
          !reversed.contains(item.id),
    );
  }

  Map<String, double> get quantities {
    final quantities = <String, double>{};
    for (final record in effectiveLogs) {
      quantities.update(
        record.taskId,
        (value) => value + record.quantity,
        ifAbsent: () => record.quantity,
      );
    }
    return quantities;
  }

  int usedOn(LogicalDate date) => effectiveLogs
      .where((item) => item.date == date)
      .fold(0, (minutes, record) => minutes + record.actualMinutes);

  ScheduleInput input(Goal value, LogicalDate date) => ScheduleInput(
    today: date,
    startDate: value.startDate,
    deadline: value.deadline,
    tasks: value.tasks.map((task) => task.engine).toList(),
    completedQuantity: quantities,
    availability: value.calendar,
    todayUsedMinutes: usedOn(date),
    todaySkippedTaskIds: effectiveLogs
        .where((item) => item.date == date && item.skipReason != null)
        .map((item) => item.taskId).toSet(),
  );

  List<PlannedBlock> blocksOn(LogicalDate date) {
    final version = goalVersions
        .where(
          (item) =>
              (item.status == VersionStatus.active ||
                  item.status == VersionStatus.superseded) &&
              item.effectiveFrom.compareTo(date) <= 0,
        )
        .lastOrNull;
    return version?.plan.blocks.where((block) => block.date == date).toList() ??
        [];
  }

  int get xp => xpTransactions.fold(0, (total, row) => total + (row['xp_amount']! as int));

  int get earnedXp {
    final allGoals = [...archived, ?goal];
    final reversed = logs
        .map((item) => item.reversesId)
        .whereType<String>()
        .toSet();
    final valid = logs.where(
      (item) => item.reversesId == null && !reversed.contains(item.id),
    );
    final daily = <LogicalDate, int>{};
    final dailyLimits = <LogicalDate, int>{
      for (final item in logs.reversed)
        if (item.sessionId != null && item.dailyXpLimit != null) item.date: item.dailyXpLimit!,
    };
    var bonuses = 0;
    for (final item in valid.where((item) => item.sessionId != null)) {
      final owner = allGoals
          .where((goal) => goal.id == item.goalId)
          .firstOrNull;
      final limit = ((owner?.calendar.minutesOn(item.date) ?? 0) * 1.5).floor();
      daily.update(
        item.date,
        (value) => value + item.actualMinutes,
        ifAbsent: () => item.actualMinutes,
      );
      dailyLimits.putIfAbsent(item.date, () => limit);
    }
    for (final value in allGoals) {
      final sums = <String, double>{};
      final goalLogs = valid.where((item) => item.goalId == value.id);
      final quantitiesByDate = <LogicalDate, Map<String, double>>{};
      for (final item in goalLogs) {
        sums.update(
          item.taskId,
          (quantity) => quantity + item.quantity,
          ifAbsent: () => item.quantity,
        );
        quantitiesByDate.putIfAbsent(item.date, () => {}).update(
          item.taskId,
          (quantity) => quantity + item.quantity,
          ifAbsent: () => item.quantity,
        );
      }
      for (final task in value.tasks.where(
        (task) => task.unit != CompletionUnit.minutes,
      )) {
        if (completionFraction(task.engine, sums[task.engine.id] ?? 0) >= 1) {
          bonuses += 10;
        }
      }
      if (goalProgress(value.tasks.map((task) => task.engine), sums) >= 1) {
        bonuses += 300;
      }
      final requiredTasks = value.tasks
          .where((task) => task.engine.priority == TaskPriority.required)
          .map((task) => task.engine.id).toSet();
      for (final entry in quantitiesByDate.entries) {
        final covering = versions.where((version) => version.goalId == value.id &&
            version.effectiveFrom.compareTo(entry.key) <= 0 &&
            (version.status == VersionStatus.active || version.status == VersionStatus.superseded));
        final lastDate = covering.lastOrNull?.effectiveFrom;
        final baseline = covering.where((version) => version.effectiveFrom == lastDate).firstOrNull;
        final mission = baseline?.plan.blocks.where((block) => block.date == entry.key &&
            requiredTasks.contains(block.taskId)).toList() ?? [];
        if (mission.isNotEmpty && mission.every((block) =>
            (entry.value[block.taskId] ?? 0) + 1e-9 >= block.quantity)) {
          bonuses += 20;
        }
      }
    }
    return bonuses +
        daily.entries.fold<int>(
          0,
          (sum, entry) => sum + math.min(entry.value, dailyLimits[entry.key]!),
        );
  }

  PlannerState copyWith({
    Goal? goal,
    bool clearGoal = false,
    List<ExecutionRecord>? logs,
    List<PlanVersion>? versions,
    FocusSession? session,
    bool clearSession = false,
    int? dayStart,
    int? reminderMinutes,
    int? quietStart,
    int? quietEnd,
    bool? onboarded,
    LogicalDate? lastRollover,
    Map<String, String>? reflections,
    List<Goal>? archived,
    List<Map<String, Object?>>? xpTransactions,
  }) => PlannerState(
    goal: clearGoal ? null : goal ?? this.goal,
    logs: logs ?? this.logs,
    versions: versions ?? this.versions,
    session: clearSession ? null : session ?? this.session,
    dayStart: dayStart ?? this.dayStart,
    reminderMinutes: reminderMinutes ?? this.reminderMinutes,
    quietStart: quietStart ?? this.quietStart,
    quietEnd: quietEnd ?? this.quietEnd,
    onboarded: onboarded ?? this.onboarded,
    lastRollover: lastRollover ?? this.lastRollover,
    reflections: reflections ?? this.reflections,
    archived: archived ?? this.archived,
    xpTransactions: xpTransactions ?? this.xpTransactions,
  );

  factory PlannerState.fromJson(Map<String, dynamic> json) => PlannerState(
    goal: json['goal'] == null
        ? null
        : Goal.fromJson(json['goal'] as Map<String, dynamic>),
    logs: (json['logs'] as List)
        .map((row) => ExecutionRecord.fromJson(row as Map<String, dynamic>))
        .toList(),
    versions: (json['versions'] as List)
        .map((row) => PlanVersion.fromJson(row as Map<String, dynamic>))
        .toList(),
    session: json['session'] == null
        ? null
        : FocusSession.fromJson(json['session'] as Map<String, dynamic>),
    dayStart: json['day_start'] as int? ?? 240,
    reminderMinutes: json['reminder_minutes'] as int? ?? -1,
    quietStart: json['quiet_start'] as int? ?? 1320,
    quietEnd: json['quiet_end'] as int? ?? 480,
    onboarded: json['onboarded'] as bool? ?? false,
    lastRollover: json['last_rollover'] == null
        ? null
        : readDate(json['last_rollover']),
    reflections: Map<String, String>.from(
      json['reflections'] as Map? ?? const {},
    ),
    archived: [
      for (final row in json['archived'] as List? ?? const [])
        Goal.fromJson(row as Map<String, dynamic>),
    ],
    xpTransactions: List<Map<String, Object?>>.from(json['xp_transactions'] as List? ?? const []),
  );

  Map<String, Object?> toJson() => {
    'goal': goal?.toJson(),
    'session': session?.toJson(),
    'day_start': dayStart,
    'reminder_minutes': reminderMinutes,
    'quiet_start': quietStart,
    'quiet_end': quietEnd,
    'onboarded': onboarded,
    'last_rollover': lastRollover?.toString(),
    'reflections': reflections,
    'archived': archived.map((goal) => goal.toJson()).toList(),
  };

  String exportJson() => const JsonEncoder.withIndent('  ').convert({
    ...toJson(),
    'execution_logs': logs.map((item) => item.toJson()).toList(),
    'plan_versions': versions.map((item) => item.toJson()).toList(),
    'xp_transactions': xpTransactions,
  });
}

final class Planner extends AsyncNotifier<PlannerState> {
  Clock get clock => ref.read(clockProvider);
  LocalDatabase get _db => ref.read(databaseProvider);
  Future<void> _writes = Future.value();

  LogicalDate dateFor(PlannerState value, [DateTime? instant]) =>
      LogicalDate.seoul(
        instant ?? clock.now(),
        dayStartMinutes: value.dayStart,
      );

  @override
  Future<PlannerState> build() async {
    final saved = PlannerState.fromJson(await _db.load());
    return _rollover(saved);
  }

  Future<void> _update(Future<PlannerState> Function(PlannerState) change) {
    final next = _writes.then((_) async {
      final current = await future;
      final updated = await change(current);
      if (!identical(current, updated)) state = AsyncData(updated);
    });
    _writes = next.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return next;
  }

  Future<PlannerState> _save(
    PlannerState value, {
    List<PlanVersion> changed = const [],
    ExecutionRecord? record,
  }) async {
    Map<String, Object?>? xpTransaction;
    if (record != null) {
      final withoutRecord = value.copyWith(logs: value.logs
          .where((item) => item.id != record.id).toList());
      final delta = value.earnedXp - withoutRecord.earnedXp;
      final amount = record.reversesId == null ? math.max(0, delta) : delta;
      if (amount != 0) {
        xpTransaction = {
          'source_id': record.id,
          'xp_amount': amount,
          'created_at': record.endedAt.toUtc().toIso8601String(),
        };
        value = value.copyWith(xpTransactions: [...value.xpTransactions, xpTransaction]);
      }
    }
    await _db.write(
      state: value.toJson(),
      versions: changed.map((item) => item.toJson()).toList(),
      record: record?.toJson(),
      xp: xpTransaction,
    );
    return value;
  }

  Future<void> finishOnboarding() =>
      _update((value) => _save(value.copyWith(onboarded: true)));
  Future<void> refreshDay() => _update(_rollover);

  Future<void> changeReminders({
    int? reminderMinutes,
    int? quietStart,
    int? quietEnd,
  }) => _update(
    (value) => _save(
      value.copyWith(
        reminderMinutes: reminderMinutes,
        quietStart: quietStart,
        quietEnd: quietEnd,
      ),
    ),
  );

  Future<PlannerState> _rollover(
    PlannerState value, {
    bool force = false,
    ExecutionRecord? record,
  }) {
    final today = dateFor(value);
    final goal = value.goal;
    if (goal == null ||
        goal.paused ||
        (value.active?.effectiveFrom.compareTo(today) ?? 0) > 0 ||
        (!force && today == value.lastRollover)) {
      return force ? _save(value, record: record) : Future.value(value);
    }
    return _version(
      value,
      goal,
      buildSchedule(value.input(goal, today)),
      effectiveFrom: today,
      reason: record != null ? '실행 기록 반영' : '일정 재배치',
      record: record,
    );
  }

  Future<PlannerState> _version(
    PlannerState value,
    Goal goal,
    SchedulePlan plan, {
    required LogicalDate effectiveFrom,
    required String reason,
    bool approved = false,
    bool recovery = false,
    ExecutionRecord? record,
  }) {
    final base = value.active;
    if ((base?.effectiveFrom.compareTo(effectiveFrom) ?? 0) > 0) {
      throw StateError('현재 계획의 적용일 이후에 다시 변경해 주세요.');
    }
    int severity(GoalStatus status) =>
        status == GoalStatus.completed ? -1 : status.index;
    final auto =
        approved ||
        base == null ||
        severity(plan.status) <= severity(base.plan.status);
    final version = PlanVersion(
      id: ids.v7(),
      goalId: goal.id,
      number: value.versions.where((item) => item.goalId == goal.id).length + 1,
      baseId: base?.id,
      effectiveFrom: effectiveFrom,
      status: auto ? VersionStatus.active : VersionStatus.pending,
      plan: plan,
      reason: reason,
      createdAt: clock.now(),
      recovery: recovery,
    );
    final changed = <PlanVersion>[];
    final history = value.versions.map((item) {
      if (item.goalId != goal.id) return item;
      final VersionStatus newStatus;
      if (item.status == VersionStatus.pending) {
        newStatus = VersionStatus.rejected;
      } else if (auto && item.status == VersionStatus.active) {
        newStatus = VersionStatus.superseded;
      } else {
        return item;
      }
      final updated = item.withStatus(newStatus);
      changed.add(updated);
      return updated;
    }).toList();
    return _save(
      value.copyWith(
        goal: goal,
        versions: [...history, version],
        lastRollover: effectiveFrom,
      ),
      changed: [...changed, version],
      record: record,
    );
  }

  Future<void> createGoal(Goal goal) => _update((value) {
    if (value.goal != null) throw StateError('진행 중인 목표가 있습니다.');
    final today = dateFor(value);
    return _version(
      value,
      goal,
      buildSchedule(value.input(goal, today)),
      effectiveFrom: today,
      reason: '첫 계획 승인',
      approved: true,
    );
  });

  Future<void> changeDayStart(int minutes) => _update((value) {
    if (minutes < 0 || minutes >= 1440) throw ArgumentError.value(minutes);
    return _rollover(value.copyWith(dayStart: minutes), force: true);
  });

  Future<void> changeAvailability(AvailabilityCalendar calendar) => _update(
    (value) => _rollover(
      value.copyWith(goal: value.goal?.copyWith(calendar: calendar)),
      force: true,
    ),
  );

  Future<void> approvePending(String id) => _update((value) {
    final goal = value.goal;
    final plan = value.pending;
    if (goal == null || plan == null || plan.id != id) {
      throw StateError('일정이 변경되었습니다. 비교 화면을 다시 열어 주세요.');
    }
    final today = dateFor(value);
    return _version(
      value,
      goal,
      buildSchedule(value.input(goal, today)),
      effectiveFrom: today,
      reason: '대기 계획 승인',
      approved: true,
    );
  });

  Future<void> recover(RecoveryKind kind, Set<String> excluded) => _update((
    value,
  ) {
    final goal = value.goal;
    if (goal == null || value.freeRecoveryRemaining == 0 || goal.paused) {
      throw StateError('사용 가능한 무료 복구가 없습니다.');
    }
    final option = simulateRecovery(
      value.input(goal, dateFor(value)),
      excludedRequired: excluded,
    ).singleWhere((item) => item.kind == kind);
    final existing = {for (final task in goal.tasks) task.engine.id: task};
    final next = goal.copyWith(
      deadline: option.input.deadline,
      calendar: kind == RecoveryKind.pause
          ? goal.calendar
          : option.input.availability,
      paused: kind == RecoveryKind.pause,
      tasks: [
        for (final task in option.input.tasks)
          GoalTask(
            engine: task,
            title: existing[task.id]!.title,
            unit: existing[task.id]!.unit,
          ),
      ],
    );
    if (value.session != null &&
        !next.tasks.any((task) => task.engine.id == value.session!.taskId)) {
      throw StateError('진행 중인 타이머를 종료한 다음 작업 범위를 변경해 주세요.');
    }
    return _version(
      value,
      next,
      option.plan,
      effectiveFrom: option.input.today,
      reason: '복구 제안 승인',
      approved: true,
      recovery: true,
    );
  });

  Future<void> resumeGoal() => _update((value) {
    final goal = value.goal;
    if (goal == null || !goal.paused) return Future.value(value);
    return _rollover(
      value.copyWith(goal: goal.copyWith(paused: false)),
      force: true,
    );
  });

  Future<void> startSession(String taskId, int minutes, ExecutionMode mode) =>
      _update((value) {
        if (value.session != null || value.goal?.paused != false) {
          throw StateError('이미 진행 중인 타이머가 있거나 목표가 일시 중지되었습니다.');
        }
        if (minutes < 1 ||
            !value.goal!.tasks.any((task) => task.engine.id == taskId)) {
          throw StateError('실행할 작업과 목표 시간을 확인해 주세요.');
        }
        return _save(
          value.copyWith(
            session: FocusSession(
              id: ids.v7(),
              taskId: taskId,
              startedAt: clock.now(),
              targetMinutes: minutes,
              mode: mode,
            ),
          ),
        );
      });

  Future<void> toggleTimer() => _update(
    (value) =>
        _save(value.copyWith(session: value.session?.togglePause(clock.now()))),
  );

  Future<void> recordExecution({
    required String taskId,
    required double quantity,
    required int actualMinutes,
    String note = '',
    SkipReason? reason,
    String? sessionId,
  }) => _update((value) {
    final goal = value.goal;
    if (goal == null || !goal.tasks.any((task) => task.engine.id == taskId)) {
      throw StateError('작업이 변경되었습니다.');
    }
    final session = sessionId == null ? null : value.session;
    if (sessionId != null &&
        (session?.id != sessionId || session?.taskId != taskId)) {
      throw StateError('종료된 타이머입니다.');
    }
    if (!quantity.isFinite ||
        quantity < 0 ||
        actualMinutes < 0 ||
        (quantity == 0 &&
            actualMinutes == 0 &&
            reason == null &&
            session == null)) {
      throw StateError('실행량이나 미실행 사유를 입력해 주세요.');
    }
    final now = clock.now();
    final record = ExecutionRecord(
      id: ids.v7(),
      goalId: goal.id,
      taskId: taskId,
      date: dateFor(value, now),
      startedAt:
          session?.startedAt ?? now.subtract(Duration(minutes: actualMinutes)),
      endedAt: now,
      actualMinutes: actualMinutes,
      quantity: quantity,
      dailyXpLimit: session == null ? null : (goal.calendar.minutesOn(dateFor(value, now)) * 1.5).floor(),
      sessionId: session?.id,
      skipReason: reason,
      note: note,
      mode: session?.mode ?? ExecutionMode.normal,
    );
    return _rollover(
      value.copyWith(
        logs: [...value.logs, record],
        clearSession: session != null,
      ),
      force: true,
      record: record,
    );
  });

  Future<void> reverse(ExecutionRecord original) => _update((value) {
    if (!value.effectiveLogs.any((item) => item.id == original.id)) {
      throw StateError('이미 정정되었거나 다른 목표의 기록입니다.');
    }
    final record = ExecutionRecord(
      id: ids.v7(),
      goalId: original.goalId,
      taskId: original.taskId,
      date: original.date,
      startedAt: original.startedAt,
      endedAt: clock.now(),
      actualMinutes: -original.actualMinutes,
      quantity: -original.quantity,
      reversesId: original.id,
      note: '사용자가 실행 기록을 취소함',
    );
    return _rollover(
      value.copyWith(logs: [...value.logs, record]),
      force: true,
      record: record,
    );
  });

  Future<void> archive(String reflection) => _update((value) {
    final goal = value.goal;
    if (goal == null ||
        value.session != null ||
        goalProgress(goal.tasks.map((task) => task.engine), value.quantities) <
            1) {
      throw StateError('목표를 완료하고 타이머를 종료한 다음 보관해 주세요.');
    }
    return _save(
      value.copyWith(
        clearGoal: true,
        archived: [...value.archived, goal],
        reflections: {...value.reflections, goal.id: reflection},
      ),
    );
  });
}
