import { useEffect, useRef, useState, useSyncExternalStore } from 'react';
import { ActivityIndicator, AppState, BackHandler, Pressable, StyleSheet, Text, View } from 'react-native';
import { StatusBar } from 'expo-status-bar';
import { SafeAreaProvider, SafeAreaView } from 'react-native-safe-area-context';
import { planner } from './data/store';
import { refreshReminders } from './data/reminders';
import { logicalDate } from './domain/engine';
import { Body, Button, Card, Heading, Muted, Page, palette, Progress, Title } from './ui/components';
import GoalWizard from './ui/GoalWizard';
import Home, { run } from './ui/Home';
import { AnalysisScreen, CalendarScreen, MateScreen, RecoveryScreen, SettingsScreen } from './ui/Screens';

const tabs = ['홈', '계획', '분석', '메이트', '설정'] as const;
type Tab = typeof tabs[number];
type Screen = 'tabs' | 'new' | 'recovery';

export default function App() {
  return <SafeAreaProvider><StatusBar style="dark" /><Workspace /></SafeAreaProvider>;
}

function Workspace() {
  const snapshot = useSyncExternalStore(planner.subscribe, planner.getSnapshot);
  const state = snapshot.state;
  const [tab, setTab] = useState<Tab>('홈');
  const [screen, setScreen] = useState<Screen>('tabs');
  const [now, setNow] = useState(Date.now);
  const remindersActive = useRef(false);

  useEffect(() => { void planner.initialize(); }, []);

  useEffect(() => {
    if (!state) return;
    const refresh = () => {
      setNow(Date.now());
      if (AppState.currentState === 'active') run(planner.refresh);
    };
    const listener = AppState.addEventListener('change', (next) => { if (next === 'active') refresh(); });
    const timer = setInterval(refresh, 30_000);
    return () => { listener.remove(); clearInterval(timer); };
  }, [state !== null]);

  useEffect(() => {
    if (!state) return;
    const enabled = state.reminderMinutes !== null;
    const decreased = remindersActive.current && !enabled;
    remindersActive.current = enabled;
    void refreshReminders(state, decreased).catch(() => undefined);
  }, [state]);

  useEffect(() => {
    if (screen === 'tabs') return;
    const listener = BackHandler.addEventListener('hardwareBackPress', () => {
      setScreen('tabs');
      return true;
    });
    return () => listener.remove();
  }, [screen]);

  function home() { setTab('홈'); setScreen('tabs'); }
  if (!state) return <SafeAreaView style={styles.root}>
    {snapshot.error ? <Page>
      <Title>계획 메이트</Title><Body>{snapshot.error}</Body><Button label="다시 열기" onPress={() => void planner.initialize()} />
    </Page> : <View style={styles.loading}><ActivityIndicator color={palette.primary} accessibilityLabel="기기 저장소 준비 중" /></View>}
  </SafeAreaView>;
  if (!state.onboarded) return <SafeAreaView style={styles.root}><Onboarding /></SafeAreaView>;

  const today = logicalDate(now, state.dayStart);
  const goal = state.goal;
  let content;
  if (screen === 'new' && !goal) content = <GoalWizard today={today} onFinish={home} />;
  else if (screen === 'recovery' && goal) content = <RecoveryScreen state={state} goal={goal} today={today} onFinish={home} />;
  else if (tab === '설정') content = <SettingsScreen state={state} />;
  else if (tab === '메이트') content = <MateScreen state={state} />;
  else if (!goal) content = <Page>
    <Card tinted>
      <Title>목표까지 함께</Title>
      <Body>목표와 마감일을 정하면 가용 시간에 맞춰 오늘 할 일을 나눠드려요.</Body>
      <Button label="새 목표 만들기" onPress={() => setScreen('new')} />
    </Card>
  </Page>;
  else if (tab === '계획') content = <CalendarScreen key={goal.id} state={state} goal={goal} today={today} />;
  else if (tab === '분석') content = <AnalysisScreen state={state} goal={goal} today={today} />;
  else content = <Home key={goal.id} state={state} goal={goal} today={today}
    onRecovery={() => setScreen('recovery')} onArchived={home} />;

  return <SafeAreaView style={styles.root}>
    <View style={styles.header}>
      {screen !== 'tabs' && <Pressable accessibilityRole="button" accessibilityLabel="돌아가기"
        onPress={() => setScreen('tabs')} style={styles.back}><Text style={styles.backLabel}>‹</Text></Pressable>}
      <Heading>{screen === 'new' ? '새 목표' : screen === 'recovery' ? '계획 복구' : '계획 메이트'}</Heading>
    </View>
    <View style={styles.content}>{content}</View>
    {screen === 'tabs' && <View style={styles.tabBar}>
      {tabs.map((name) => <Pressable accessibilityRole="tab" accessibilityState={{ selected: name === tab }}
        key={name} onPress={() => setTab(name)} style={[styles.tab, name === tab && styles.selected]}>
        <Text style={[styles.tabLabel, name === tab && styles.selectedLabel]}>{name}</Text>
      </Pressable>)}
    </View>}
  </SafeAreaView>;
}

const messages = [
  ['목표까지 함께', '목표와 마감일을 정하고 오늘 할 일부터 확인해 보세요.'],
  ['내 시간에 맞는 계획', '쓸 수 있는 시간을 기준으로 작업을 배치해요. 계획이 밀리면 가능한 대안을 비교할 수 있어요.'],
  ['오늘부터 한 걸음', '집중한 시간과 작업 진도를 인터넷 연결 없이 기기에 기록해요.'],
];
function Onboarding() {
  const [page, setPage] = useState(0);
  return <Page>
    <Muted>계획 메이트</Muted>
    <Progress value={(page + 1) / messages.length} label="시작 안내" />
    <Card tinted>
      <Title>{messages[page][0]}</Title>
      <Body>{messages[page][1]}</Body>
    </Card>
    <Button label={page === 2 ? '이 기기에서 시작' : '다음'} onPress={() =>
      page === 2 ? run(planner.finishOnboarding) : setPage(page + 1)} />
    {page > 0 && <Button label="이전" secondary onPress={() => setPage(page - 1)} />}
  </Page>;
}

const styles = StyleSheet.create({
  root: { flex: 1, backgroundColor: palette.paper },
  content: { flex: 1 },
  loading: { flex: 1, justifyContent: 'center', alignItems: 'center' },
  header: { paddingHorizontal: 18, minHeight: 52, flexDirection: 'row', alignItems: 'center',
    borderBottomWidth: StyleSheet.hairlineWidth, borderBottomColor: palette.border },
  back: { width: 44, minHeight: 44, justifyContent: 'center' },
  backLabel: { color: palette.primary, fontSize: 33 },
  tabBar: { flexDirection: 'row', gap: 4, paddingHorizontal: 8, paddingVertical: 8,
    borderTopWidth: StyleSheet.hairlineWidth, borderTopColor: palette.border, backgroundColor: palette.surface },
  tab: { flex: 1, minHeight: 46, justifyContent: 'center', alignItems: 'center', borderRadius: 14, paddingHorizontal: 2 },
  selected: { backgroundColor: palette.tint },
  tabLabel: { fontSize: 14, color: palette.muted, fontWeight: '600', textAlign: 'center' },
  selectedLabel: { color: palette.primary, fontWeight: '800' },
});
