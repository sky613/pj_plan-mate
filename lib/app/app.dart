import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/goals/presentation/goal_wizard.dart';
import '../features/notifications/local_reminders.dart';
import '../features/planning/application/planner.dart';
import '../features/planning/presentation/common.dart';
import '../features/planning/presentation/plan_views.dart';
import 'theme.dart';

final routerProvider = Provider((ref) {
  final router = GoRouter(
    routes: [
      ShellRoute(
        builder: (context, state, child) =>
            MainShell(location: state.uri.path, child: child),
        routes: [
          GoRoute(path: '/', builder: (_, _) => const PlannerPage(tab: 0)),
          GoRoute(path: '/plan', builder: (_, _) => const PlannerPage(tab: 1)),
          GoRoute(
            path: '/analytics',
            builder: (_, _) => const PlannerPage(tab: 2),
          ),
          GoRoute(path: '/mate', builder: (_, _) => const PlannerPage(tab: 3)),
          GoRoute(
            path: '/settings',
            builder: (_, _) => const PlannerPage(tab: 4),
          ),
        ],
      ),
      GoRoute(path: '/new', builder: (_, _) => const GoalWizard()),
      GoRoute(path: '/recovery', builder: (_, _) => const RecoveryPage()),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});

class PlanMateApp extends ConsumerWidget {
  const PlanMateApp({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
    title: '계획 메이트',
    theme: planMateTheme(Brightness.light),
    darkTheme: planMateTheme(Brightness.dark),
    locale: const Locale('ko'),
    supportedLocales: const [Locale('ko')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    routerConfig: ref.watch(routerProvider),
  );
}

class MainShell extends ConsumerStatefulWidget {
  const MainShell({required this.location, required this.child, super.key});
  final String location;
  final Widget child;

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell>
    with WidgetsBindingObserver {
  static const routes = ['/', '/plan', '/analytics', '/mate', '/settings'];
  static const labels = ['홈', '계획', '분석', '메이트', '설정'];
  Timer? dayTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    dayTimer = Timer.periodic(const Duration(minutes: 1), (_) => refreshDay());
  }

  void refreshDay() {
    if (ref.read(plannerProvider).hasValue) {
      unawaited(
        runAction(context, ref.read(plannerProvider.notifier).refreshDay),
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refreshDay();
  }

  @override
  void dispose() {
    dayTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(plannerProvider, (previous, next) {
      final value = next.asData?.value;
      if (value == null) return;
      final reminders = ref.read(remindersProvider);
      final now = ref.read(clockProvider).now();
      unawaited(
        reminders.refresh(value, now).catchError((
          Object error,
          StackTrace stack,
        ) {
          debugPrint('Local reminder update failed: ${error.runtimeType}');
        }),
      );
    });
    final index = routes.indexOf(widget.location);
    final loaded = ref.watch(plannerProvider);
    final onboarding = loaded.asData?.value.onboarded ?? true;
    return Scaffold(
      appBar: AppBar(title: Text(index == 0 ? '계획 메이트' : labels[index])),
      body: onboarding ? widget.child : const _Onboarding(),
      bottomNavigationBar: onboarding
          ? NavigationBar(
              selectedIndex: index,
              onDestinationSelected: (index) => context.go(routes[index]),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.home_outlined),
                  label: '홈',
                ),
                NavigationDestination(
                  icon: Icon(Icons.calendar_month_outlined),
                  label: '계획',
                ),
                NavigationDestination(icon: Icon(Icons.bar_chart), label: '분석'),
                NavigationDestination(
                  icon: Icon(Icons.spa_outlined),
                  label: '메이트',
                ),
                NavigationDestination(
                  icon: Icon(Icons.settings_outlined),
                  label: '설정',
                ),
              ],
            )
          : null,
    );
  }
}

class _Onboarding extends ConsumerStatefulWidget {
  const _Onboarding();
  @override
  ConsumerState<_Onboarding> createState() => _OnboardingState();
}

class _OnboardingState extends ConsumerState<_Onboarding> {
  int page = 0;
  static const titles = ['목표까지 함께', '내 시간에 맞는 계획', '오늘부터 한 걸음'];
  static const descriptions = [
    '목표와 마감일을 정하고, 오늘 할 일부터 확인해 보세요.',
    '실제로 쓸 수 있는 시간에 맞춰 할 일을 배치해요. 계획이 밀렸을 때는 가능한 대안을 비교할 수 있어요.',
    '집중한 시간과 작업 진도를 기록하세요. 인터넷 연결 없이도 기기에 저장돼요.',
  ];
  static const icons = [
    Icons.spa_outlined,
    Icons.event_available_outlined,
    Icons.timer_outlined,
  ];

  @override
  Widget build(BuildContext context) => PageList(
    children: [
      const SizedBox(height: 28),
      Icon(icons[page], size: 96, color: Theme.of(context).colorScheme.primary),
      Text(
        titles[page],
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.headlineMedium,
      ),
      Text(descriptions[page], textAlign: TextAlign.center),
      const SizedBox(height: 20),
      FilledButton(
        onPressed: page < 2
            ? () => setState(() => page++)
            : () => runAction(
                context,
                ref.read(plannerProvider.notifier).finishOnboarding,
              ),
        child: Text(page < 2 ? '다음' : '이 기기에서 시작'),
      ),
    ],
  );
}
