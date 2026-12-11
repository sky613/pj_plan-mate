part of 'plan_views.dart';

class RecoveryPage extends ConsumerStatefulWidget {
  const RecoveryPage({super.key});
  @override
  ConsumerState<RecoveryPage> createState() => _RecoveryPageState();
}

class _RecoveryPageState extends ConsumerState<RecoveryPage> {
  final excluded = <String>{};
  bool saving = false;

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(plannerProvider).asData?.value;
    final goal = value?.goal;
    final planner = ref.read(plannerProvider.notifier);
    final pending = value?.pending;
    final input = value == null || goal == null
        ? null
        : value.input(goal, planner.dateFor(value));
    final options = input == null
        ? <RecoveryOption>[]
        : simulateRecovery(input, excludedRequired: excluded);
    return Scaffold(
      appBar: AppBar(title: const Text('계획 복구')),
      body: PageList(
        children: [
          if (value == null || goal == null)
            const Section(child: Text('먼저 목표를 만들어 주세요.')),
          if (value != null && goal != null) ...[
            Text('승인 가능한 무료 복구 ${value.freeRecoveryRemaining}회'),
            if ((pending ?? value.active) case final version?)
              Section(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(pending == null ? '현재 계획' : '승인 대기 계획'),
                    PlanSummary(version.plan),
                    if (pending != null)
                      FilledButton(
                        onPressed: saving
                            ? null
                            : () => apply(
                                () => planner.approvePending(pending.id),
                              ),
                        child: const Text('재배치 계획 승인'),
                      ),
                  ],
                ),
              ),
            if (!goal.paused && value.freeRecoveryRemaining > 0) ...[
              ExpansionTile(
                title: const Text('줄일 필수 작업 선택'),
                children: [
                  for (final task in goal.tasks.where(
                    (task) => task.engine.priority == TaskPriority.required,
                  ))
                    CheckboxListTile(
                      title: Text(task.title),
                      value: excluded.contains(task.engine.id),
                      onChanged: (checked) => setState(() {
                        if (checked ?? false) {
                          excluded.add(task.engine.id);
                        } else {
                          excluded.remove(task.engine.id);
                        }
                      }),
                    ),
                ],
              ),
              for (final option in options)
                Section(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        recoveryLabel(option.kind),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      if (option.kind == RecoveryKind.pause)
                        const Text('다시 시작할 때까지 앞으로 할 일을 배치하지 않아요.')
                      else ...[
                        PlanSummary(option.plan),
                        Text('마감일 ${option.input.deadline}'),
                        if (option.plan.blocks.isNotEmpty)
                          Text(
                            '첫 실행일 ${option.plan.blocks.first.date} · 배치 ${option.plan.blocks.length}건',
                          ),
                      ],
                      const SizedBox(height: 8),
                      OutlinedButton(
                        onPressed: saving
                            ? null
                            : () async {
                                final approved = await showDialog<bool>(
                                  context: context,
                                  builder: (context) => AlertDialog(
                                    title: Text(recoveryLabel(option.kind)),
                                    content: const Text(
                                      '새 계획을 적용하고 무료 복구 1회를 사용할까요?',
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () => Navigator.pop(context),
                                        child: const Text('돌아가기'),
                                      ),
                                      FilledButton(
                                        onPressed: () =>
                                            Navigator.pop(context, true),
                                        child: const Text('승인'),
                                      ),
                                    ],
                                  ),
                                );
                                if (mounted && approved == true) {
                                  await apply(
                                    () => planner.recover(
                                      option.kind,
                                      Set.of(excluded),
                                    ),
                                  );
                                }
                              },
                        child: const Text('이 대안 선택'),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ],
      ),
    );
  }

  Future<void> apply(Future<void> Function() action) async {
    setState(() => saving = true);
    await runAction(context, () async {
      await action();
      if (mounted) context.pop();
    });
    if (mounted) setState(() => saving = false);
  }

  String recoveryLabel(RecoveryKind kind) => switch (kind) {
    RecoveryKind.availability => '실행하는 날의 가용 시간 30분 늘리기',
    RecoveryKind.omitOptional => '선택 작업 제외',
    RecoveryKind.reduceScope => '선택한 필수 작업 제외',
    RecoveryKind.deadline => '마감일 7일 연장',
    RecoveryKind.pause => '목표 일시 중지',
  };
}

class _Analytics extends StatelessWidget {
  const _Analytics({
    required this.value,
    required this.goal,
    required this.today,
  });
  final PlannerState value;
  final Goal goal;
  final LogicalDate today;

  @override
  Widget build(BuildContext context) {
    final logs = value.effectiveLogs.toList();
    final effort = logs.fold<int>(0, (sum, item) => sum + item.actualMinutes);
    final progress = goalProgress(
      goal.tasks.map((item) => item.engine),
      value.quantities,
    );
    final totalPlanned = goal.tasks.fold<int>(
      0,
      (sum, item) => sum + item.engine.estimatedMinutes,
    );
    final weekly = List.generate(7, (index) => today.addDays(index - 6));
    final maxMinutes = weekly.fold<int>(
      1,
      (maximum, date) => math.max(maximum, value.usedOn(date)),
    );
    final reasons = logs
        .map((record) => record.skipReason)
        .whereType<SkipReason>()
        .toList();
    final recoveryVersions = value.goalVersions
        .where((item) => item.recovery)
        .toList();
    final recovered = recoveryVersions
        .where(
          (version) => logs.any(
            (record) =>
                record.actualMinutes > 0 &&
                !record.startedAt.isBefore(version.createdAt) &&
                !record.startedAt.isAfter(
                  version.createdAt.add(const Duration(hours: 72)),
                ),
          ),
        )
        .length;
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
              const SizedBox(height: 10),
              Text('필수 작업 진행률 ${(progress * 100).toStringAsFixed(1)}%'),
              Text('누적 실행 $effort분 · 작업 예상 $totalPlanned분'),
              Text('승인한 복구 ${value.recoveries}회'),
              if (recoveryVersions.isNotEmpty)
                Text('복구 후 72시간 내 재실행 $recovered/${recoveryVersions.length}회'),
            ],
          ),
        ),
        Section(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '최근 7일 실행 시간',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              for (final date in weekly) ...[
                const SizedBox(height: 10),
                Text('$date · ${value.usedOn(date)}분'),
                LinearProgressIndicator(value: value.usedOn(date) / maxMinutes),
              ],
            ],
          ),
        ),
        if (reasons.isNotEmpty)
          Section(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('미실행 사유', style: Theme.of(context).textTheme.titleLarge),
                for (final reason in reasons.toSet())
                  Text(
                    '${skipLabel(reason)} · ${reasons.where((item) => item == reason).length}회',
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Mate extends StatelessWidget {
  const _Mate({required this.value});
  final PlannerState value;

  @override
  Widget build(BuildContext context) {
    final xp = value.xp;
    final level = xp ~/ 100 + 1;
    return PageList(
      children: [
        Section(
          child: Column(
            children: [
              const Icon(Icons.spa_rounded, size: 96),
              Text('새싹 메이트', style: Theme.of(context).textTheme.headlineSmall),
              Text('레벨 $level · $xp XP'),
              const SizedBox(height: 10),
              LinearProgressIndicator(value: (xp % 100) / 100),
              const SizedBox(height: 12),
              Text(
                value.session == null
                    ? '오늘도 한 걸음 더 가까워졌어!'
                    : '집중하는 동안 여기서 함께할게.',
              ),
            ],
          ),
        ),
        for (final goal in value.archived)
          Section(
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.emoji_events_outlined),
              title: Text(goal.title),
              subtitle: Text(value.reflections[goal.id] ?? ''),
            ),
          ),
      ],
    );
  }
}

class _Completion extends ConsumerStatefulWidget {
  const _Completion({required this.value, required this.goal});
  final PlannerState value;
  final Goal goal;
  @override
  ConsumerState<_Completion> createState() => _CompletionState();
}

class _CompletionState extends ConsumerState<_Completion> {
  final reflection = TextEditingController();
  @override
  void dispose() {
    reflection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final logs = widget.value.effectiveLogs;
    final actual = logs.fold<int>(0, (sum, item) => sum + item.actualMinutes);
    final days = logs
        .where((item) => item.actualMinutes > 0 || item.quantity > 0)
        .map((item) => item.date)
        .toSet()
        .length;
    return Section(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.emoji_events_outlined, size: 42),
          Text('목표를 완료했어요', style: Theme.of(context).textTheme.headlineSmall),
          Text('누적 $actual분 · 실행 $days일 · 복구 ${widget.value.recoveries}회'),
          const SizedBox(height: 12),
          TextField(
            controller: reflection,
            maxLines: 3,
            decoration: const InputDecoration(labelText: '회고 (선택)'),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: widget.value.session != null
                ? null
                : () => runAction(context, () async {
                    await ref
                        .read(plannerProvider.notifier)
                        .archive(reflection.text.trim());
                    if (context.mounted) context.push('/new');
                  }),
            child: const Text('완료 기록 저장 · 다음 목표'),
          ),
        ],
      ),
    );
  }
}

class _Settings extends ConsumerWidget {
  const _Settings({required this.value});
  final PlannerState value;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hour = value.dayStart ~/ 60;
    final minute = value.dayStart % 60;
    return PageList(
      children: [
        const Section(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.phone_android),
            title: Text('기기 저장 모드'),
            subtitle: Text('계정과 기기 간 동기화는 연결되어 있지 않아요.'),
          ),
        ),
        Section(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('하루 시작 시간 · 한국 시간'),
            subtitle: Text(
              '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}',
            ),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () async {
              final time = await showTimePicker(
                context: context,
                initialTime: TimeOfDay(hour: hour, minute: minute),
              );
              if (context.mounted && time != null) {
                await runAction(
                  context,
                  () => ref
                      .read(plannerProvider.notifier)
                      .changeDayStart(time.hour * 60 + time.minute),
                );
              }
            },
          ),
        ),
        OutlinedButton.icon(
          onPressed: () => runAction(context, () async {
            await Clipboard.setData(ClipboardData(text: value.exportJson()));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('JSON 데이터를 클립보드에 복사했어요.')),
              );
            }
          }),
          icon: const Icon(Icons.content_copy),
          label: const Text('데이터 내보내기 · JSON 복사'),
        ),
        Section(
          child: Column(
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('기기 알림'),
                value: value.reminderMinutes >= 0,
                onChanged: (enabled) => runAction(context, () async {
                  final planner = ref.read(plannerProvider.notifier);
                  if (enabled &&
                      !await ref.read(remindersProvider).requestPermission()) {
                    throw StateError('기기 설정에서 알림 권한을 허용해 주세요.');
                  }
                  await planner.changeReminders(
                    reminderMinutes: enabled ? 1140 : -1,
                  );
                }),
              ),
              if (value.reminderMinutes >= 0)
                _timeSetting(
                  context,
                  '알림 시간',
                  value.reminderMinutes,
                  (minutes) => ref
                      .read(plannerProvider.notifier)
                      .changeReminders(reminderMinutes: minutes),
                ),
              _timeSetting(
                context,
                '방해 금지 시작',
                value.quietStart,
                (minutes) => ref
                    .read(plannerProvider.notifier)
                    .changeReminders(quietStart: minutes),
              ),
              _timeSetting(
                context,
                '방해 금지 종료',
                value.quietEnd,
                (minutes) => ref
                    .read(plannerProvider.notifier)
                    .changeReminders(quietEnd: minutes),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

Widget _timeSetting(
  BuildContext context,
  String title,
  int minutes,
  Future<void> Function(int) save,
) {
  final time = TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60);
  return ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: Text(time.format(context)),
    onTap: () async {
      final result = await showTimePicker(context: context, initialTime: time);
      if (context.mounted && result != null) {
        await runAction(context, () => save(result.hour * 60 + result.minute));
      }
    },
  );
}
