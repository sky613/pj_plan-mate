import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:schedule_engine/schedule_engine.dart';

import '../../planning/application/planner.dart';
import '../../planning/domain/records.dart';
import '../../planning/presentation/common.dart';

class GoalWizard extends ConsumerStatefulWidget {
  const GoalWizard({super.key});
  @override
  ConsumerState<GoalWizard> createState() => _GoalWizardState();
}

class _GoalWizardState extends ConsumerState<GoalWizard> {
  static const categories = [
    '자격증',
    '시험',
    '취업',
    '이직',
    '개발',
    '사이드 프로젝트',
    '외국어',
    '독서',
    '자기계발',
    '사용자 정의',
  ];
  static const weekdays = ['월', '화', '수', '목', '금', '토', '일'];
  static const steps = ['목표', '마감과 완료 기준', '가용 시간', '현재 진행 수준', '작업과 계획'];
  final title = TextEditingController();
  final criteria = TextEditingController();
  final description = TextEditingController();
  final weekly = List.generate(
    7,
    (index) => TextEditingController(text: index < 5 ? '60' : '0'),
  );
  final exceptions = <LogicalDate, int>{};
  final tasks = <GoalTask>[];
  int step = 0;
  String category = categories.first;
  LogicalDate? deadline;
  String? message;
  bool saving = false;

  @override
  void dispose() {
    title.dispose();
    criteria.dispose();
    description.dispose();
    for (final controller in weekly) {
      controller.dispose();
    }
    super.dispose();
  }

  Goal draft(LogicalDate today) => Goal(
    id: ids.v7(),
    title: title.text.trim(),
    category: category,
    criteria: criteria.text.trim(),
    description: description.text.trim(),
    startDate: today,
    deadline: deadline ?? today.addDays(30),
    tasks: List.of(tasks),
    calendar: AvailabilityCalendar(
      weekly: {
        for (var i = 0; i < weekly.length; i++)
          i + 1: int.tryParse(weekly[i].text) ?? 0,
      },
      exceptions: Map.of(exceptions),
    ),
  );

  void next(LogicalDate today) {
    final error = switch (step) {
      0 when title.text.trim().isEmpty => '목표 이름을 입력해 주세요.',
      1 when criteria.text.trim().isEmpty => '완료를 판단할 수 있는 기준을 입력해 주세요.',
      1 when (deadline ?? today).compareTo(today) < 0 => '마감일을 오늘 이후로 선택해 주세요.',
      2
          when weekly.any((field) {
            final minutes = int.tryParse(field.text);
            return minutes == null || minutes < 0 || minutes > 1440;
          }) =>
        '요일별 가용 시간은 0~1440분으로 입력해 주세요.',
      _ => null,
    };
    setState(() {
      message = error;
      if (error == null) step++;
    });
  }

  Future<void> loadTemplate() async {
    await runAction(context, () async {
      final data = jsonDecode(
        await rootBundle.loadString('assets/templates/goals.json'),
      ) as Map<String, dynamic>;
      if (!mounted) return;
      final rows = (data[category] ?? data['자기계발']) as List<dynamic>;
      setState(() {
        for (final entry in rows) {
          final row = entry as List<dynamic>;
          final minutes = row[1] as int;
          tasks.add(
            GoalTask(
              engine: EngineTask(
                id: ids.v7(),
                estimatedMinutes: minutes,
                targetQuantity: minutes.toDouble(),
                sortOrder: tasks.length,
              ),
              title: row[0] as String,
              unit: CompletionUnit.minutes,
            ),
          );
        }
      });
    });
  }

  Future<void> editTask([int? index]) async {
    final task = await showDialog<GoalTask>(
      context: context,
      builder: (_) => _TaskEditor(
        task: index == null ? null : tasks[index],
        order: index ?? tasks.length,
      ),
    );
    if (!mounted || task == null) return;
    setState(() {
      if (index == null) {
        tasks.add(task);
      } else {
        tasks[index] = task;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(plannerProvider).asData?.value;
    final planner = ref.read(plannerProvider.notifier);
    if (value == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final today = planner.dateFor(value);
    final preview = step == 4 && tasks.isNotEmpty
        ? buildSchedule(value.input(draft(today), today))
        : null;
    return Scaffold(
      appBar: AppBar(title: Text(steps[step])),
      body: PageList(
        children: [
          LinearProgressIndicator(value: (step + 1) / steps.length),
          if (step == 0) ...[
            TextField(
              controller: title,
              maxLength: 80,
              decoration: const InputDecoration(labelText: '목표 이름'),
            ),
            DropdownButtonFormField<String>(
              initialValue: category,
              decoration: const InputDecoration(labelText: '카테고리'),
              items: [
                for (final item in categories)
                  DropdownMenuItem(value: item, child: Text(item)),
              ],
              onChanged: (value) =>
                  setState(() => category = value ?? category),
            ),
          ],
          if (step == 1) ...[
            OutlinedButton.icon(
              onPressed: () async {
                final result = await pickDate(
                  context,
                  deadline ?? today.addDays(30),
                );
                if (mounted && result != null) {
                  setState(() => deadline = result);
                }
              },
              icon: const Icon(Icons.calendar_today_outlined),
              label: Text('마감일 ${deadline ?? today.addDays(30)}'),
            ),
            TextField(
              controller: criteria,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: '완료 기준',
                hintText: '예) 기출문제 5회분을 풀고 오답을 정리하기',
              ),
            ),
          ],
          if (step == 2) ...[
            const Text('가용 시간이 0분인 날은 휴식일로 설정돼요.'),
            for (var index = 0; index < weekly.length; index++)
              TextField(
                controller: weekly[index],
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: '${weekdays[index]}요일 가용 시간',
                  suffixText: '분',
                ),
              ),
            for (final entry in exceptions.entries)
              ListTile(
                title: Text('${entry.key} · 휴식일'),
                trailing: IconButton(
                  tooltip: '제외 날짜 삭제',
                  onPressed: () => setState(() => exceptions.remove(entry.key)),
                  icon: const Icon(Icons.close),
                ),
              ),
            OutlinedButton.icon(
              onPressed: () async {
                final date = await pickDate(context, today);
                if (mounted && date != null) {
                  setState(() => exceptions[date] = 0);
                }
              },
              icon: const Icon(Icons.event_busy_outlined),
              label: const Text('제외 날짜 추가'),
            ),
          ],
          if (step == 3)
            TextField(
              controller: description,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: '현재 진행 수준 (선택)',
                hintText: '이미 끝낸 부분과 남은 과정을 적어두세요.',
              ),
            ),
          if (step == 4) ...[
            for (var index = 0; index < tasks.length; index++)
              ListTile(
                title: Text(tasks[index].title),
                subtitle: Text(
                  '${tasks[index].engine.estimatedMinutes}분 · ${tasks[index].engine.priority == TaskPriority.required ? '필수' : '선택'}',
                ),
                onTap: () => editTask(index),
                trailing: IconButton(
                  tooltip: '작업 삭제',
                  onPressed: () => setState(() => tasks.removeAt(index)),
                  icon: const Icon(Icons.delete_outline),
                ),
              ),
            OutlinedButton.icon(
              onPressed: () => editTask(),
              icon: const Icon(Icons.add),
              label: const Text('작업 추가'),
            ),
            if (tasks.isEmpty)
              OutlinedButton.icon(
                onPressed: loadTemplate,
                icon: const Icon(Icons.list_alt_outlined),
                label: const Text('카테고리 템플릿 사용'),
              ),
            if (preview != null) ...[
              Section(child: PlanSummary(preview)),
              ...preview.blocks
                  .take(30)
                  .map(
                    (block) => Text(
                      '${block.date} · ${tasks.firstWhere((task) => task.engine.id == block.taskId).title} · ${block.minutes}분',
                    ),
                  ),
              if (preview.blocks.length > 30)
                Text('계획 승인 후 전체 일정 ${preview.blocks.length}건을 볼 수 있어요.'),
            ],
          ],
          if (message != null)
            Text(
              message!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.all(16),
        child: OverflowBar(
          alignment: MainAxisAlignment.end,
          spacing: 12,
          children: [
            if (step > 0)
              TextButton(
                onPressed: saving
                    ? null
                    : () => setState(() {
                        step--;
                        message = null;
                      }),
                child: const Text('이전'),
              ),
            if (step < 4)
              FilledButton(
                onPressed: () => next(today),
                child: const Text('다음'),
              )
            else
              FilledButton(
                onPressed:
                    saving ||
                        !tasks.any(
                          (task) =>
                              task.engine.priority == TaskPriority.required,
                        )
                    ? null
                    : () async {
                        setState(() => saving = true);
                        await runAction(context, () async {
                          await planner.createGoal(draft(today));
                          if (context.mounted) context.go('/');
                        });
                        if (mounted) setState(() => saving = false);
                      },
                child: const Text('계획 승인 · 목표 시작'),
              ),
          ],
        ),
      ),
    );
  }
}

class _TaskEditor extends StatefulWidget {
  const _TaskEditor({required this.task, required this.order});
  final GoalTask? task;
  final int order;

  @override
  State<_TaskEditor> createState() => _TaskEditorState();
}

class _TaskEditorState extends State<_TaskEditor> {
  late final title = TextEditingController(text: widget.task?.title ?? '');
  late final minutes = TextEditingController(
    text: '${widget.task?.engine.estimatedMinutes ?? 30}',
  );
  late final quantity = TextEditingController(
    text: quantityLabel(widget.task?.engine.targetQuantity ?? 1),
  );
  late var unit = widget.task?.unit ?? CompletionUnit.minutes;
  late var required = widget.task?.engine.priority != TaskPriority.optional;
  late var split = widget.task?.engine.splittable ?? true;
  String? error;

  @override
  void dispose() {
    title.dispose();
    minutes.dispose();
    quantity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('작업 편집'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: title,
            decoration: const InputDecoration(labelText: '작업 이름'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: minutes,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: '예상 소요 시간(분)'),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<CompletionUnit>(
            initialValue: unit,
            decoration: const InputDecoration(labelText: '완료 단위'),
            items: [
              for (final item in CompletionUnit.values)
                DropdownMenuItem(value: item, child: Text(unitLabel(item))),
            ],
            onChanged: (value) => setState(() => unit = value ?? unit),
          ),
          if (unit != CompletionUnit.minutes) ...[
            const SizedBox(height: 12),
            TextField(
              controller: quantity,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(labelText: '목표 수량'),
            ),
          ],
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: required,
            title: const Text('필수 작업'),
            onChanged: (value) => setState(() => required = value),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: split,
            title: const Text('여러 날로 분할'),
            onChanged: (value) => setState(() => split = value),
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
          final target = unit == CompletionUnit.minutes
              ? time?.toDouble()
              : double.tryParse(quantity.text);
          if (title.text.trim().isEmpty ||
              time == null ||
              time < 1 ||
              time > 525600 ||
              target == null ||
              !target.isFinite ||
              target <= 0) {
            setState(() => error = '작업 이름, 예상 시간, 목표 수량을 확인해 주세요.');
            return;
          }
          Navigator.pop(
            context,
            GoalTask(
              engine: EngineTask(
                id: widget.task?.engine.id ?? ids.v7(),
                estimatedMinutes: time,
                targetQuantity: target,
                priority: required
                    ? TaskPriority.required
                    : TaskPriority.optional,
                splittable: split,
                sortOrder: widget.order,
                dependsOn: widget.task?.engine.dependsOn ?? const [],
              ),
              title: title.text.trim(),
              unit: unit,
            ),
          );
        },
        child: const Text('저장'),
      ),
    ],
  );
}
