import 'package:material_ui/material_ui.dart';
import 'package:schedule_engine/schedule_engine.dart';

import '../domain/records.dart';

String statusLabel(GoalStatus status) => switch (status) {
  GoalStatus.normal => '순조로움',
  GoalStatus.caution => '주의',
  GoalStatus.atRisk => '계획 조정 필요',
  GoalStatus.overdue => '마감일 지남',
  GoalStatus.completed => '목표 완료',
};

String unitLabel(CompletionUnit unit) => switch (unit) {
  CompletionUnit.minutes => '분',
  CompletionUnit.count => '개',
  CompletionUnit.pages => '쪽',
  CompletionUnit.checklist => '항목',
};

String skipLabel(SkipReason reason) => switch (reason) {
  SkipReason.noTime => '시간이 부족했어요',
  SkipReason.tired => '피곤했어요',
  SkipReason.tooHard => '작업이 어려웠어요',
  SkipReason.tookLonger => '다른 작업이 길어졌어요',
  SkipReason.otherSchedule => '다른 일정이 생겼어요',
  SkipReason.other => '기타',
};

String quantityLabel(double quantity) => quantity == quantity.roundToDouble()
    ? quantity.toStringAsFixed(0)
    : quantity.toStringAsFixed(2);

Future<void> runAction(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } on Object catch (error) {
    if (!context.mounted) return;
    final text = error is StateError
        ? error.message
        : '변경을 저장할 수 없어요. 다시 시도해 주세요.';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }
}

class Section extends StatelessWidget {
  const Section({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(padding: const EdgeInsets.all(18), child: child),
  );
}

class PageList extends StatelessWidget {
  const PageList({required this.children, super.key});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 25),
        children: [
          for (final child in children)
            Padding(padding: const EdgeInsets.only(bottom: 14), child: child),
        ],
      ),
    ),
  );
}

class PlanSummary extends StatelessWidget {
  const PlanSummary(this.plan, {super.key});

  final SchedulePlan plan;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        statusLabel(plan.status),
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 8),
      Text(
        '필수 작업 ${plan.requiredRemainingMinutes}분 · 가용 시간 ${plan.totalAvailableMinutes}분',
      ),
      Text(
        '부하율 ${plan.loadRate == null ? '계산 불가' : '${plan.loadRate!.toStringAsFixed(1)}%'}',
      ),
      Text('배치하지 못한 필수 작업 ${plan.unplacedRequiredMinutes}분'),
      if (plan.unplacedOptionalMinutes > 0)
        Text('배치하지 못한 선택 작업 ${plan.unplacedOptionalMinutes}분'),
    ],
  );
}

Future<LogicalDate?> pickDate(BuildContext context, LogicalDate initial) async {
  final now = DateTime.parse('$initial');
  final result = await showDatePicker(
    context: context,
    initialDate: now,
    firstDate: DateTime(2000),
    lastDate: DateTime(2100, 12, 31),
  );
  return result == null
      ? null
      : LogicalDate(result.year, result.month, result.day);
}
