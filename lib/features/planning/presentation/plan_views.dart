import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:schedule_engine/schedule_engine.dart';

import '../../notifications/local_reminders.dart';
import '../application/planner.dart';
import '../domain/records.dart';
import 'common.dart';

part 'secondary_views.dart';

class PlannerPage extends ConsumerWidget {
  const PlannerPage({required this.tab, super.key});
  final int tab;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ref
      .watch(plannerProvider)
      .when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => Center(
          child: FilledButton(
            onPressed: () => ref.invalidate(plannerProvider),
            child: const Text('저장소 다시 열기'),
          ),
        ),
        data: (value) {
          final planner = ref.read(plannerProvider.notifier);
          final today = planner.dateFor(value);
          final goal = value.goal;
          if (tab == 4) return _Settings(value: value);
          if (tab == 3) return _Mate(value: value);
          if (goal == null) {
            return PageList(
              children: [
                const Section(child: Text('마감일까지 할 일을 나눠 오늘의 계획을 만들어 보세요.')),
                FilledButton.icon(
                  onPressed: () => context.push('/new'),
                  icon: const Icon(Icons.add),
                  label: const Text('새 목표 만들기'),
                ),
              ],
            );
          }
          return switch (tab) {
            0 => _Home(value: value, goal: goal, today: today),
            1 => _Calendar(value: value, goal: goal, today: today),
            _ => _Analytics(value: value, goal: goal, today: today),
          };
        },
      );
}

class _Home extends ConsumerWidget {
  const _Home({required this.value, required this.goal, required this.today});
  final PlannerState value;
  final Goal goal;
  final LogicalDate today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final planner = ref.read(plannerProvider.notifier);
    final possible = value.pending?.plan ?? value.active?.plan;
    final progress = goalProgress(
      goal.tasks.map((item) => item.engine),
      value.quantities,
    );
    final days = today.daysUntil(goal.deadline);
    final schedule = value.blocksOn(today);
    final tasks = {for (final task in goal.tasks) task.engine.id: task};
    final outstanding = schedule.where((block) {
      final task = tasks[block.taskId]?.engine;
      return task != null &&
          completionFraction(task, value.quantities[task.id] ?? 0) < 1;
    }).toList();
    final latest = value.effectiveLogs
        .where((record) => record.date == today)
        .toList()
        .reversed;
    final current = value.session;
    final remaining = math.max(
      0,
      goal.calendar.minutesOn(today) - value.usedOn(today),
    );
    final planned = outstanding.fold<int>(
      0,
      (total, block) => total + block.minutes,
    );
    return PageList(
      children: [
        Section(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                goal.title,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 6),
              Text(
                '${days == 0
                    ? 'D-Day'
                    : days > 0
                    ? 'D-$days'
                    : 'D+${-days}'} · ${goal.paused ? '일시 중지' : statusLabel(possible?.status ?? GoalStatus.normal)}',
              ),
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: progress,
                semanticsLabel: '목표 진행률',
              ),
              const SizedBox(height: 6),
              Text('필수 작업 진행률 ${(progress * 100).toStringAsFixed(1)}%'),
            ],
          ),
        ),
        if (current != null)
          _TimerCard(
            value: value,
            session: current,
            task: tasks[current.taskId],
          ),
        if (!goal.paused && (value.pending != null ||
            possible?.status == GoalStatus.atRisk ||
            possible?.status == GoalStatus.overdue))
          Section(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '배치하지 못한 필수 작업 ${possible?.unplacedRequiredMinutes ?? 0}분',
                ),
                if (value.pending != null) const Text('재배치 계획을 확인해 주세요.'),
                TextButton(
                  onPressed: () => context.push('/recovery'),
                  child: const Text('계획 복구'),
                ),
              ],
            ),
          ),
        if (goal.paused)
          FilledButton(
            onPressed: () => runAction(context, planner.resumeGoal),
            child: const Text('목표 다시 시작'),
          )
        else if (progress < 1) ...[
          Text('오늘의 미션', style: Theme.of(context).textTheme.titleLarge),
          Text('계획 $planned분 · 실행 ${value.usedOn(today)}분 · 남은 가용 $remaining분'),
          if (outstanding.isEmpty) const Section(child: Text('오늘 남은 일정이 없어요.')),
          for (final block in outstanding)
            _Mission(
              task: tasks[block.taskId]!,
              minutes: block.minutes,
              canStart: current == null,
              value: value,
            ),
          if (outstanding.isNotEmpty)
            OutlinedButton.icon(
              onPressed: current != null
                  ? null
                  : () => _chooseMode(
                      context,
                      planner,
                      tasks[outstanding.first.taskId]!,
                      outstanding.first.minutes,
                    ),
              icon: const Icon(Icons.play_circle_outline),
              label: const Text('라이트 · 최소 실행'),
            ),
          if (outstanding.isEmpty && current == null)
            for (final task in goal.tasks.where(
              (task) =>
                  completionFraction(
                    task.engine,
                    value.quantities[task.engine.id] ?? 0,
                  ) <
                  1,
            ))
              OutlinedButton(
                onPressed: () => _recordDialog(context, planner, task, value),
                child: Text('${task.title} 실행량 기록'),
              ),
          if (value.pending == null &&
              possible?.status != GoalStatus.atRisk &&
              possible?.status != GoalStatus.overdue)
            TextButton(
              onPressed: () => context.push('/recovery'),
              child: const Text('계획 복구'),
            ),
        ] else
          _Completion(value: value, goal: goal),
        if (latest.isNotEmpty)
          Text('오늘의 실행 기록', style: Theme.of(context).textTheme.titleLarge),
        for (final record in latest)
          Section(
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tasks[record.taskId]?.title ?? '이전 계획의 작업'),
              subtitle: Text(
                record.skipReason == null
                    ? '${record.actualMinutes}분 · 완료량 ${quantityLabel(record.quantity)}${record.note.isEmpty ? '' : '\n${record.note}'}'
                    : skipLabel(record.skipReason!),
              ),
              trailing: TextButton(
                onPressed: () async {
                  final result = await showDialog<bool>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('실행 기록을 취소할까요?'),
                      content: const Text('정정 기록을 추가하고 진행률을 다시 계산해요.'),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('돌아가기'),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('기록 취소'),
                        ),
                      ],
                    ),
                  );
                  if (context.mounted && result == true) {
                    await runAction(context, () => planner.reverse(record));
                  }
                },
                child: const Text('정정'),
              ),
            ),
          ),
      ],
    );
  }
}

class _Mission extends ConsumerWidget {
  const _Mission({
    required this.task,
    required this.minutes,
    required this.canStart,
    required this.value,
  });
  final GoalTask task;
  final int minutes;
  final bool canStart;
  final PlannerState value;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final planner = ref.read(plannerProvider.notifier);
    return Section(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(task.title, style: Theme.of(context).textTheme.titleMedium),
          Text(
            '${task.engine.priority == TaskPriority.required ? '핵심' : '선택'} · $minutes분',
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              FilledButton(
                onPressed: canStart
                    ? () => runAction(
                        context,
                        () => planner.startSession(
                          task.engine.id,
                          minutes,
                          ExecutionMode.normal,
                        ),
                      )
                    : null,
                child: const Text('실행 시작'),
              ),
              TextButton(
                onPressed: () => _recordDialog(context, planner, task, value),
                child: const Text('실행량 기록'),
              ),
              TextButton(
                onPressed: () async {
                  final reason = await showModalBottomSheet<SkipReason>(
                    context: context,
                    builder: (context) => SafeArea(
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          for (final item in SkipReason.values)
                            ListTile(
                              title: Text(skipLabel(item)),
                              onTap: () => Navigator.pop(context, item),
                            ),
                        ],
                      ),
                    ),
                  );
                  if (context.mounted && reason != null) {
                    await runAction(
                      context,
                      () => planner.recordExecution(
                        taskId: task.engine.id,
                        quantity: 0,
                        actualMinutes: 0,
                        reason: reason,
                      ),
                    );
                  }
                },
                child: const Text('오늘 미실행'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

Future<void> _chooseMode(
  BuildContext context,
  Planner planner,
  GoalTask task,
  int minutes,
) async {
  final mode = await showModalBottomSheet<ExecutionMode>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.bolt_outlined),
            title: const Text('라이트 · 오늘 작업의 절반'),
            onTap: () => Navigator.pop(context, ExecutionMode.light),
          ),
          ListTile(
            leading: const Icon(Icons.timer_outlined),
            title: const Text('최소 실행 · 5~15분'),
            onTap: () => Navigator.pop(context, ExecutionMode.minimum),
          ),
          ListTile(
            leading: const Icon(Icons.nightlight_outlined),
            title: const Text('지금은 휴식'),
            onTap: () => Navigator.pop(context),
          ),
        ],
      ),
    ),
  );
  if (!context.mounted || mode == null) return;
  final target = mode == ExecutionMode.light
      ? (minutes / 2).ceil()
      : minutes.clamp(5, 15);
  await runAction(
    context,
    () => planner.startSession(task.engine.id, target, mode),
  );
}

class _TimerCard extends ConsumerStatefulWidget {
  const _TimerCard({
    required this.value,
    required this.session,
    required this.task,
  });
  final PlannerState value;
  final FocusSession session;
  final GoalTask? task;

  @override
  ConsumerState<_TimerCard> createState() => _TimerCardState();
}

class _TimerCardState extends ConsumerState<_TimerCard> {
  Timer? refresh;
  @override
  void initState() {
    super.initState();
    refresh = Timer.periodic(
      const Duration(seconds: 1),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    refresh?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final planner = ref.read(plannerProvider.notifier);
    final session = widget.session;
    final elapsed = session.elapsedAt(planner.clock.now());
    final seconds = (elapsed.inSeconds % 60).toString().padLeft(2, '0');
    return Section(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.task?.title ?? '집중 타이머'),
          Text(
            '${elapsed.inMinutes}:$seconds',
            style: Theme.of(context).textTheme.displaySmall,
          ),
          Text('목표 ${session.targetMinutes}분'),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: () => runAction(context, planner.toggleTimer),
                child: Text(session.pausedAt == null ? '일시 정지' : '재개'),
              ),
              if (widget.task case final task?)
                FilledButton(
                  onPressed: () => _recordDialog(
                    context,
                    planner,
                    task,
                    widget.value,
                    session: session,
                  ),
                  child: const Text('종료 및 기록'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

Future<void> _recordDialog(
  BuildContext context,
  Planner planner,
  GoalTask task,
  PlannerState state, {
  FocusSession? session,
}) async {
  final result =
      await showDialog<({int minutes, double quantity, String note})>(
        context: context,
        builder: (_) => _ExecutionEditor(
          task: task,
          elapsed: session?.elapsedAt(planner.clock.now()).inMinutes,
          remaining: math.max(
            0.0,
            task.engine.targetQuantity -
                (state.quantities[task.engine.id] ?? 0),
          ),
        ),
      );
  if (!context.mounted || result == null) return;
  await runAction(
    context,
    () => planner.recordExecution(
      taskId: task.engine.id,
      quantity: result.quantity,
      actualMinutes: result.minutes,
      note: result.note,
      sessionId: session?.id,
    ),
  );
}

class _ExecutionEditor extends StatefulWidget {
  const _ExecutionEditor({
    required this.task,
    required this.elapsed,
    required this.remaining,
  });
  final GoalTask task;
  final int? elapsed;
  final double remaining;

  @override
  State<_ExecutionEditor> createState() => _ExecutionEditorState();
}

class _ExecutionEditorState extends State<_ExecutionEditor> {
  late final minutes = TextEditingController(text: '${widget.elapsed ?? 0}');
  late final quantity = TextEditingController(
    text: widget.task.unit == CompletionUnit.minutes
        ? quantityLabel(
            math.min(widget.remaining, (widget.elapsed ?? 0).toDouble()),
          )
        : '0',
  );
  final note = TextEditingController();
  String? error;
  @override
  void dispose() {
    minutes.dispose();
    quantity.dispose();
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.task.title),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: minutes,
            readOnly: widget.elapsed != null,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: '실제 실행(분)'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: quantity,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: '완료량(${unitLabel(widget.task.unit)})',
            ),
          ),
          TextButton(
            onPressed: () => quantity.text = quantityLabel(widget.remaining),
            child: const Text('작업 완료량 모두 기록'),
          ),
          TextField(
            controller: note,
            maxLines: 2,
            decoration: const InputDecoration(labelText: '메모 (선택)'),
          ),
          if (error != null) Text(error!),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('취소'),
      ),
      FilledButton(
        onPressed: () {
          final time = int.tryParse(minutes.text);
          final count = double.tryParse(quantity.text);
          if (time == null ||
              time < 0 ||
            (widget.elapsed == null && time > 1440) ||
              count == null ||
              !count.isFinite ||
              count < 0) {
            setState(() => error = '실행 시간과 완료량을 확인해 주세요.');
            return;
          }
          Navigator.pop(context, (
            minutes: time,
            quantity: count,
            note: note.text.trim(),
          ));
        },
        child: const Text('실행 기록 저장'),
      ),
    ],
  );
}

class _Calendar extends ConsumerStatefulWidget {
  const _Calendar({
    required this.value,
    required this.goal,
    required this.today,
  });
  final PlannerState value;
  final Goal goal;
  final LogicalDate today;
  @override
  ConsumerState<_Calendar> createState() => _CalendarState();
}

class _CalendarState extends ConsumerState<_Calendar> {
  int period = 1;
  LogicalDate? from;

  @override
  Widget build(BuildContext context) {
    final start = from ?? widget.today;
    final titleById = <String, String>{
      for (final task in widget.goal.tasks) task.engine.id: task.title,
    };
    return PageList(
      children: [
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 0, label: Text('일간')),
            ButtonSegment(value: 1, label: Text('주간')),
            ButtonSegment(value: 2, label: Text('월간')),
          ],
          selected: {period},
          onSelectionChanged: (value) => setState(() => period = value.single),
        ),
        OutlinedButton.icon(
          onPressed: () async {
            final date = await pickDate(context, start);
            if (mounted && date != null) setState(() => from = date);
          },
          icon: const Icon(Icons.calendar_today_outlined),
          label: Text('$start'),
        ),
        OutlinedButton.icon(
          onPressed: () => _availability(
            context,
            ref.read(plannerProvider.notifier),
            widget.goal,
            start,
          ),
          icon: const Icon(Icons.tune),
          label: const Text('가용 시간 변경'),
        ),
        if (widget.value.active case final version?)
          Section(child: PlanSummary(version.plan)),
        for (var index = 0; index < [1, 7, 30][period]; index++)
          if (widget.value.blocksOn(start.addDays(index)).isNotEmpty ||
              period == 0 ||
              index == 0)
            Section(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${start.addDays(index)} · 가용 ${widget.goal.calendar.minutesOn(start.addDays(index))}분',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (widget.value.blocksOn(start.addDays(index)).isEmpty)
                    const Text('배치된 작업 없음'),
                  for (final block in widget.value.blocksOn(
                    start.addDays(index),
                  ))
                    Text(
                      '${titleById[block.taskId] ?? '이전 계획의 작업'} · ${block.minutes}분 · ${_blockStatus(block)}',
                    ),
                ],
              ),
            ),
      ],
    );
  }

  String _blockStatus(PlannedBlock block) {
    final records = widget.value.effectiveLogs.where(
      (item) => item.date == block.date && item.taskId == block.taskId,
    );
    final quantity = records.fold<double>(
      0,
      (sum, item) => sum + item.quantity,
    );
    if (quantity + 1e-9 >= block.quantity) return '완료';
    if (quantity > 0 || records.any((item) => item.actualMinutes > 0)) {
      return '부분 실행';
    }
    if (records.any((item) => item.skipReason != null)) return '미실행';
    return block.date.compareTo(widget.today) < 0 ? '미실행' : '예정';
  }
}

Future<void> _availability(
  BuildContext context,
  Planner planner,
  Goal goal,
  LogicalDate date,
) async {
  final limit = await showDialog<int>(
    context: context,
    builder: (_) =>
        _AvailabilityEditor(date: date, minutes: goal.calendar.minutesOn(date)),
  );
  if (!context.mounted || limit == null) return;
  await runAction(
    context,
    () => planner.changeAvailability(
      AvailabilityCalendar(
        weekly: goal.calendar.weekly,
        exceptions: {...goal.calendar.exceptions, date: limit},
      ),
    ),
  );
}

class _AvailabilityEditor extends StatefulWidget {
  const _AvailabilityEditor({required this.date, required this.minutes});
  final LogicalDate date;
  final int minutes;
  @override
  State<_AvailabilityEditor> createState() => _AvailabilityEditorState();
}

class _AvailabilityEditorState extends State<_AvailabilityEditor> {
  late final controller = TextEditingController(text: '${widget.minutes}');
  String? error;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('${widget.date} 가용 시간'),
    content: TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(
        labelText: '가용 시간(분), 휴식일은 0',
        errorText: error,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('취소'),
      ),
      FilledButton(
        onPressed: () {
          final minutes = int.tryParse(controller.text);
          if (minutes == null || minutes < 0 || minutes > 1440) {
            setState(() => error = '0~1440분을 입력해 주세요.');
            return;
          }
          Navigator.pop(context, minutes);
        },
        child: const Text('저장'),
      ),
    ],
  );
}
