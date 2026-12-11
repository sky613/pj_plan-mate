import { useEffect, useState } from 'react';
import { Alert, Modal, StyleSheet, Text } from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';
import { blocksOn, currentVersions, effectiveLogs, elapsed, planner, quantities } from '../data/store';
import { completion, daysBetween, goalProgress, minutesOn, type LogicalDate, type Task } from '../domain/engine';
import { skipLabels, type Goal, type Mode, type Session, type SkipReason, type State } from '../domain/model';
import { Body, Button, Card, Choice, ErrorText, Field, Heading, integer, Muted, numberLabel, Page,
  palette, Progress, Row, statusLabel, Title, unitLabel } from './components';

export function run(action: () => Promise<void>) {
  void action().catch((error: unknown) => Alert.alert('변경을 적용할 수 없어요',
    error instanceof Error ? error.message : '다시 시도해 주세요.'));
}

interface Editor {
  task: Task;
  action: 'start' | 'record' | 'skip';
  minutes: number;
  session?: Session;
  endTime?: number;
}

export default function Home({ state, goal, today, onRecovery, onArchived }: {
  state: State; goal: Goal; today: LogicalDate; onRecovery: () => void; onArchived: () => void;
}) {
  const [editor, setEditor] = useState<Editor | null>(null);
  const [reflection, setReflection] = useState('');
  const logs = effectiveLogs(state);
  const totals = quantities(logs);
  const progress = goalProgress(goal.tasks, totals);
  const todaysLogs = logs.filter((item) => item.date === today);
  const used = todaysLogs.reduce((total, log) => total + log.minutes, 0);
  const skipped = new Set(todaysLogs.filter((log) => log.skipReason).map((log) => log.taskId));
  const version = currentVersions(state);
  const active = version.find((item) => item.status === 'active');
  const pending = version.findLast((item) => item.status === 'pending');
  const status = pending?.plan.status ?? active?.plan.status ?? 'normal';
  const days = daysBetween(today, goal.deadline);
  const missions = blocksOn(state, today).flatMap((block) => {
    const task = goal.tasks.find((item) => item.id === block.taskId);
    return task && !skipped.has(task.id) && completion(task, totals.get(task.id) ?? 0) < 1 ? [{ block, task }] : [];
  });
  const current = state.session;
  const currentTask = goal.tasks.find((task) => task.id === current?.taskId);
  return <Page>
    <Card tinted>
      <Muted>{days === 0 ? 'D-Day' : days > 0 ? 'D-' + days : 'D+' + -days} ·
        {' '}{goal.paused ? '일시 중지' : statusLabel[status]}</Muted>
      <Title>{goal.title}</Title>
      <Progress value={progress} label="필수 작업 진행률" />
      <Body>필수 작업 {numberLabel(progress * 100)}% 완료</Body>
    </Card>
    {current && currentTask && <Timer session={current} task={currentTask}
      onFinish={() => setEditor({ task: currentTask, action: 'record', minutes: 0, session: current, endTime: Date.now() })} />}
    {goal.paused && <Button label="목표 다시 시작" onPress={() => run(planner.resumeGoal)} />}
    {!goal.paused && (pending || status === 'atRisk' || status === 'overdue') && <Card>
      <Heading>{pending ? '승인 대기 계획' : statusLabel[status]}</Heading>
      <Muted>배치하지 못한 필수 작업 {(pending ?? active)?.plan.unplacedRequired ?? 0}분</Muted>
      <Button label="계획 복구" secondary onPress={onRecovery} />
    </Card>}
    {progress >= 1 && <Card>
      <Heading>목표를 완료했어요</Heading>
      <Muted>누적 {logs.reduce((sum, log) => sum + log.minutes, 0)}분 ·
        {' '}실행 {new Set(logs.filter((log) => log.minutes > 0 || log.quantity > 0).map((log) => log.date)).size}일</Muted>
      <Field label="회고 (선택)" multiline value={reflection} onChangeText={setReflection} />
      <Button label="완료 기록 보관" disabled={current !== null} onPress={() => run(async () => {
        await planner.archive(reflection.trim());
        onArchived();
      })} />
    </Card>}
    {!goal.paused && progress < 1 && <>
      <Heading>오늘의 미션</Heading>
      <Muted>계획 {missions.reduce((sum, item) => sum + item.block.minutes, 0)}분 ·
        {' '}실행 {used}분 · 남은 가용 {Math.max(0, minutesOn(goal.calendar, today) - used)}분</Muted>
      {missions.length === 0 && <Body>오늘 남은 일정이 없어요.</Body>}
      {missions.map(({ task, block }) => <Card key={task.id}>
        <Heading>{task.title}</Heading>
        <Muted>{task.priority === 'required' ? '핵심 미션' : '선택 미션'} · {block.minutes}분</Muted>
        <Row>
          <Button label="실행 시작" disabled={current !== null} onPress={() =>
            setEditor({ task, action: 'start', minutes: block.minutes })} />
          <Button label="실행량 기록" secondary onPress={() => setEditor({ task, action: 'record', minutes: 0 })} />
          <Button label="오늘 미실행" secondary onPress={() => setEditor({ task, action: 'skip', minutes: 0 })} />
        </Row>
      </Card>)}
      {missions.length === 0 && goal.tasks.filter((task) => completion(task, totals.get(task.id) ?? 0) < 1)
        .map((task) => <Button key={task.id} label={task.title + ' 실행량 기록'} secondary onPress={() =>
          setEditor({ task, action: 'record', minutes: 0 })} />)}
      {!pending && status !== 'atRisk' && status !== 'overdue' && <Button label="계획 복구" secondary onPress={onRecovery} />}
    </>}
    {todaysLogs.length > 0 && <Heading>오늘의 실행 기록</Heading>}
    {[...todaysLogs].reverse().map((log) => <Card key={log.id}>
      <Heading>{state.taskHistory[log.taskId] ?? '이전 계획의 작업'}</Heading>
      <Muted>{log.skipReason ? skipLabels[log.skipReason] : log.minutes + '분 · 완료량 ' + numberLabel(log.quantity)}</Muted>
      {log.note !== '' && <Body>{log.note}</Body>}
      <Button label="기록 정정" secondary onPress={() => Alert.alert('이 실행 기록을 정정할까요?',
        '정정 기록을 추가하고 진행률을 다시 계산해요.', [
          { text: '돌아가기', style: 'cancel' }, { text: '기록 정정', onPress: () => run(() => planner.reverse(log.id)) },
        ])} />
    </Card>)}
    {editor && <Modal animationType="slide" onRequestClose={() => setEditor(null)}>
      <SafeAreaView style={timerStyles.modal}>
        <ExecutionEditor editor={editor} remaining={Math.max(0, editor.task.targetQuantity - (totals.get(editor.task.id) ?? 0))}
          onClose={() => setEditor(null)} />
      </SafeAreaView>
    </Modal>}
  </Page>;
}

function Timer({ session, task, onFinish }: { session: Session; task: Task; onFinish: () => void }) {
  const [now, setNow] = useState(Date.now);
  useEffect(() => {
    const ticker = setInterval(() => setNow(Date.now()), 1000);
    return () => clearInterval(ticker);
  }, []);
  const seconds = Math.floor(elapsed(session, now) / 1000);
  const label = Math.floor(seconds / 60) + ':' + String(seconds % 60).padStart(2, '0');
  return <Card tinted>
    <Heading>{task.title}</Heading>
    <Text accessibilityLabel={'집중 시간 ' + label} style={timerStyles.timer}>{label}</Text>
    <Muted>목표 {session.targetMinutes}분 · {session.pausedAt === undefined ? '집중 중' : '일시 정지'}</Muted>
    <Row>
      <Button label={session.pausedAt === undefined ? '일시 정지' : '재개'} secondary onPress={() => run(planner.togglePause)} />
      <Button label="종료 및 기록" onPress={onFinish} />
    </Row>
  </Card>;
}

function ExecutionEditor({ editor, remaining, onClose }: { editor: Editor; remaining: number; onClose: () => void }) {
  const actual = editor.session ? Math.floor(elapsed(editor.session, editor.endTime ?? Date.now()) / 60_000) : 0;
  const [minutes, setMinutes] = useState(String(editor.action === 'start' ? editor.minutes : actual));
  const [quantity, setQuantity] = useState(editor.task.unit === 'minutes' ? numberLabel(Math.min(remaining, actual)) : '0');
  const [note, setNote] = useState('');
  const [mode, setMode] = useState<Mode>('normal');
  const [reason, setReason] = useState<SkipReason>('noTime');
  const [error, setError] = useState('');
  const [saving, setSaving] = useState(false);

  function chooseMode(item: Mode) {
    setMode(item);
    const duration = item === 'normal' ? editor.minutes : item === 'light'
      ? Math.ceil(editor.minutes / 2) : Math.max(5, Math.min(15, editor.minutes));
    setMinutes(String(duration));
  }

  async function save() {
    if (saving) return;
    const target = editor.session ? actual : integer(minutes, editor.action === 'start' ? 1 : 0, 1440);
    const amount = Number(quantity);
    if (target === null || !Number.isFinite(amount) || amount < 0 || amount > 100_000_000) {
      setError('실행 시간과 완료량을 확인해 주세요.');
      return;
    }
    setSaving(true);
    setError('');
    try {
      if (editor.action === 'start') await planner.start(editor.task.id, target, mode);
      else await planner.record({
        taskId: editor.task.id, minutes: editor.action === 'skip' ? 0 : target,
        quantity: editor.action === 'skip' ? 0 : amount, note: note.trim(),
        skipReason: editor.action === 'skip' ? reason : undefined, sessionId: editor.session?.id,
        endedAt: editor.endTime,
      });
      onClose();
    } catch (failure) {
      setError(failure instanceof Error ? failure.message : '저장하지 못했어요.');
      setSaving(false);
    }
  }

  return <Page>
    <Title>{editor.task.title}</Title>
    {editor.action === 'start' && <>
      <Heading>실행 모드</Heading>
      <Row>{([['normal', '정상'], ['light', '라이트'], ['minimum', '최소 실행']] as const)
        .map(([value, label]) => <Choice key={value} label={label} selected={value === mode} onPress={() => chooseMode(value)} />)}</Row>
      <Field label="목표 시간 (분)" keyboardType="number-pad" value={minutes} onChangeText={setMinutes} />
    </>}
    {editor.action === 'record' && <>
      <Field label="실제 실행 (분)" keyboardType="number-pad" value={minutes}
        onChangeText={setMinutes} editable={!editor.session} />
      <Field label={'완료량 (' + unitLabel[editor.task.unit] + ')'} keyboardType="decimal-pad"
        value={quantity} onChangeText={setQuantity} />
      <Button secondary label="남은 수량 모두 기록" onPress={() => setQuantity(numberLabel(remaining))} />
    </>}
    {editor.action === 'skip' && <Row>{(Object.keys(skipLabels) as SkipReason[]).map((item) =>
      <Choice key={item} label={skipLabels[item]} selected={reason === item} onPress={() => setReason(item)} />)}</Row>}
    {editor.action !== 'start' && <Field label="메모 (선택)" multiline value={note} onChangeText={setNote} />}
    {error !== '' && <ErrorText>{error}</ErrorText>}
    <Row>
      <Button label={editor.action === 'start' ? '타이머 시작' : '실행 기록 저장'} disabled={saving} onPress={() => void save()} />
      <Button label={editor.action === 'start' ? '지금은 휴식' : '취소'} secondary disabled={saving} onPress={onClose} />
    </Row>
  </Page>;
}

const timerStyles = StyleSheet.create({
  modal: { flex: 1, backgroundColor: palette.paper },
  timer: { color: palette.ink, fontVariant: ['tabular-nums'], fontSize: 42, fontWeight: '800' },
});
