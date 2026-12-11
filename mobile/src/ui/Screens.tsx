import { useState } from 'react';
import { Alert, Switch } from 'react-native';
import * as Clipboard from 'expo-clipboard';
import { addDays, daysBetween, goalProgress, isLogicalDate, minutesOn, recoveries,
  type RecoveryKind } from '../domain/engine';
import type { Goal, State } from '../domain/model';
import { skipLabels } from '../domain/model';
import { blocksOn, currentVersions, effectiveLogs, freeRecoveries, inputFor, planner, quantities } from '../data/store';
import { requestReminders } from '../data/reminders';
import { Body, Button, Card, Choice, ErrorText, Field, Heading, integer, Muted, numberLabel, Page,
  palette, parseTime, Progress, Row, Summary, timeLabel, Title, weekdays } from './components';
import { run } from './Home';

export function CalendarScreen({ state, goal, today }: { state: State; goal: Goal; today: string }) {
  const [start, setStart] = useState(today);
  const [period, setPeriod] = useState(7);
  const [limit, setLimit] = useState('');
  const [weekly, setWeekly] = useState<string[] | null>(null);
  const [error, setError] = useState('');
  const valid = isLogicalDate(start);
  const dates = valid ? Array.from({ length: period }, (_, index) => addDays(start, index)) : [];
  const active = currentVersions(state).find((item) => item.status === 'active');
  const logs = effectiveLogs(state);
  return <Page>
    <Title>계획</Title>
    <Row>{([[1, '일간'], [7, '주간'], [30, '월간']] as const).map(([days, label]) =>
      <Choice key={days} label={label} selected={days === period} onPress={() => setPeriod(days)} />)}</Row>
    <Field label="조회 시작일 (YYYY-MM-DD)" maxLength={10} value={start}
      onChangeText={(value) => { setStart(value); setLimit(''); setError(''); }} />
    {dates.length === 0 && <ErrorText>올바른 날짜를 입력해 주세요.</ErrorText>}
    {active && <Card tinted><Summary plan={active.plan} /></Card>}
    {valid && start >= today && <Card>
      <Heading>{start} 가용 시간</Heading>
      <Field label="가용 시간 (분)" keyboardType="number-pad" value={limit}
        placeholder={String(minutesOn(goal.calendar, start))} onChangeText={setLimit} />
      <Button secondary label="선택 날짜 변경" onPress={() => {
        const minutes = integer(limit, 0, 1440);
        if (minutes === null) { setError('가용 시간은 0~1440분으로 입력해 주세요.'); return; }
        setError('');
        run(() => planner.changeDateAvailability(start, minutes));
      }} />
    </Card>}
    <Button label={weekly ? '요일별 가용 시간 편집 닫기' : '요일별 가용 시간 변경'} secondary onPress={() =>
      setWeekly(weekly ? null : weekdays.map((_, index) => String(goal.calendar.weekly[index + 1] ?? 0)))} />
    {weekly && <Card>
      {weekdays.map((day, index) => <Field key={day} label={day + '요일 (분)'} keyboardType="number-pad"
        value={weekly[index]} onChangeText={(text) => setWeekly((current) => current?.map((value, at) => index === at ? text : value) ?? null)} />)}
      <Button secondary label="요일별 가용 시간 저장" onPress={() => {
        if (weekly.some((value) => integer(value, 0, 1440) === null)) {
          setError('가용 시간은 0~1440분으로 입력해 주세요.'); return;
        }
        setError('');
        run(async () => {
          await planner.setAvailability({ weekly: Object.fromEntries(weekly.map((value, index) => [index + 1, Number(value)])) });
          setWeekly(null);
        });
      }} />
    </Card>}
    {error !== '' && <ErrorText>{error}</ErrorText>}
    {dates.map((date) => {
      const blocks = blocksOn(state, date);
      const daily = logs.filter((log) => log.date === date);
      if (period > 1 && date !== start && blocks.length === 0 && daily.length === 0) return null;
      return <Card key={date}>
        <Heading>{date}</Heading>
        {blocks.length === 0 && daily.length === 0 && <Muted>배치된 작업 없음</Muted>}
        {blocks.map((block) => <Body key={block.taskId}>
          {state.taskHistory[block.taskId]} · {block.minutes}분 {date < today ? '' : '예정'}
        </Body>)}
        {daily.map((log) => <Muted key={log.id}>
          {state.taskHistory[log.taskId]} · {log.skipReason ? skipLabels[log.skipReason] : log.minutes + '분 실행'}
        </Muted>)}
      </Card>;
    })}
  </Page>;
}

const recoveryLabel: Record<RecoveryKind, string> = {
  availability: '실행하는 날의 가용 시간 30분 늘리기', omitOptional: '선택 작업 제외',
  reduceScope: '선택한 필수 작업 제외', deadline: '마감일 7일 연장', pause: '목표 일시 중지',
};

export function RecoveryScreen({ state, today, goal, onFinish }: {
  state: State; today: string; goal: Goal; onFinish: () => void;
}) {
  const [excluded, setExcluded] = useState(new Set<string>());
  const [saving, setSaving] = useState(false);
  const versions = currentVersions(state);
  const pending = versions.findLast((item) => item.status === 'pending');
  const active = versions.find((item) => item.status === 'active');
  const options = !goal.paused && freeRecoveries(state) > 0 ? recoveries(inputFor(state, goal, today), excluded) : [];
  function apply(action: () => Promise<void>) {
    if (saving) return;
    setSaving(true);
    run(async () => {
      try { await action(); onFinish(); }
      finally { setSaving(false); }
    });
  }
  return <Page>
    <Title>계획 복구</Title>
    <Muted>승인 가능한 무료 복구 {freeRecoveries(state)}회</Muted>
    {active && <Card><Heading>현재 활성 계획</Heading><Summary plan={active.plan} /></Card>}
    {pending && <Card tinted>
      <Heading>승인 대기 계획</Heading>
      <Summary plan={pending.plan} />
      <Button label="재배치 계획 승인" disabled={saving} onPress={() => apply(() => planner.approvePending(pending.id))} />
    </Card>}
    {options.length > 0 && <Card>
      <Heading>줄일 필수 작업 선택</Heading>
      <Row>{goal.tasks.filter((task) => task.priority === 'required').map((task) => <Choice key={task.id}
        label={task.title} selected={excluded.has(task.id)} onPress={() => setExcluded((current) => {
          const next = new Set(current);
          if (next.has(task.id)) next.delete(task.id); else next.add(task.id);
          return next;
        })} />)}</Row>
    </Card>}
    {options.map((item) => <Card key={item.kind}>
      <Heading>{recoveryLabel[item.kind]}</Heading>
      {item.kind === 'pause' ? <Muted>다시 시작할 때까지 앞으로 할 일을 배치하지 않아요.</Muted>
        : <><Summary plan={item.plan} /><Muted>마감일 {item.input.deadline}</Muted>
          {item.plan.blocks[0] && <Muted>첫 실행일 {item.plan.blocks[0].date} · 배치 {item.plan.blocks.length}건</Muted>}</>}
      <Button label="이 대안 선택" secondary disabled={saving} onPress={() => Alert.alert(recoveryLabel[item.kind],
        '새 계획을 적용하고 무료 복구 1회를 사용할까요?', [
          { text: '돌아가기', style: 'cancel' },
          { text: '승인', onPress: () => apply(() => planner.recover(item.kind, new Set(excluded))) },
        ])} />
    </Card>)}
  </Page>;
}

export function AnalysisScreen({ state, goal, today }: { state: State; goal: Goal; today: string }) {
  const logs = effectiveLogs(state);
  const sum = logs.reduce((total, log) => total + log.minutes, 0);
  const progress = goalProgress(goal.tasks, quantities(logs));
  const weekly = Array.from({ length: 7 }, (_, index) => addDays(today, index - 6)).map((date) => ({
    date, minutes: logs.filter((log) => log.date === date).reduce((total, log) => total + log.minutes, 0),
  }));
  const max = Math.max(1, ...weekly.map((day) => day.minutes));
  const missed = [...new Set(logs.flatMap((log) => log.skipReason ? [log.skipReason] : []))];
  const recovery = currentVersions(state).filter((version) => version.recovery);
  const resumed = recovery.filter((version) => logs.some((log) =>
    log.minutes > 0 && log.startedAt >= version.createdAt && log.startedAt <= version.createdAt + 259_200_000)).length;
  return <Page>
    <Title>실행 분석</Title>
    <Card tinted>
      <Heading>{goal.title}</Heading>
      <Progress value={progress} label="목표 진행률" />
      <Body>필수 작업 진행률 {numberLabel(progress * 100)}%</Body>
      <Muted>누적 실행 {sum}분 · 총 예상 {goal.tasks.reduce((total, task) => total + task.estimatedMinutes, 0)}분</Muted>
      <Muted>복구 승인 {recovery.length}회{recovery.length > 0 ? ' · 72시간 안에 재실행 ' + resumed + '회' : ''}</Muted>
    </Card>
    <Card>
      <Heading>최근 7일 실행 시간</Heading>
      {weekly.map((item) => <Card key={item.date}>
        <Body>{item.date} · {item.minutes}분</Body>
        <Progress value={item.minutes / max} label={item.date + ' 실행 시간'} />
      </Card>)}
    </Card>
    {missed.length > 0 && <Card><Heading>미실행 사유</Heading>{missed.map((reason) => <Body key={reason}>
      {skipLabels[reason]} · {logs.filter((log) => log.skipReason === reason).length}회
    </Body>)}</Card>}
  </Page>;
}

export function MateScreen({ state }: { state: State }) {
  const xp = state.xp.reduce((sum, item) => sum + item.amount, 0);
  return <Page>
    <Title>메이트</Title>
    <Card tinted>
      <Heading>🌱 새싹 메이트</Heading>
      <Body>레벨 {Math.floor(xp / 100) + 1} · {xp} XP</Body>
      <Progress value={xp % 100 / 100} label="다음 레벨까지 경험치" />
      <Muted>{state.session ? '집중하는 동안 여기서 함께할게.' : '오늘도 한 걸음 더 가까워졌어!'}</Muted>
    </Card>
    {state.archived.map(({ goal, reflection }) => {
      const logs = effectiveLogs(state, goal.id);
      const dates = [...new Set(logs.map((item) => item.date))].sort();
      return <Card key={goal.id}>
        <Heading>🏆 {goal.title}</Heading>
        <Muted>실행 {dates.length}일 · {dates.length ? daysBetween(goal.startDate, dates[dates.length - 1]) + 1 : 0}일간</Muted>
        {reflection !== '' && <Body>{reflection}</Body>}
      </Card>;
    })}
  </Page>;
}

export function SettingsScreen({ state }: { state: State }) {
  return <Page>
    <Title>설정</Title>
    <Card><Heading>기기 저장 모드</Heading><Muted>로그인 없이 이 기기에서 계획과 실행 기록을 관리해요.</Muted></Card>
    <Card>
      <Heading>한국 시간 기준</Heading>
      <TimeSetting key={state.dayStart} label="하루 시작 시간" value={state.dayStart}
        onSave={(dayStart) => planner.saveSettings({ dayStart })} />
    </Card>
    <Card>
      <Row>
        <Heading>기기 알림</Heading>
        <Switch accessibilityLabel="기기 알림" trackColor={{ true: palette.primary }}
          value={state.reminderMinutes !== null} onValueChange={(enabled) => run(async () => {
            if (enabled && !await requestReminders()) throw new Error('기기 설정에서 알림 권한을 허용해 주세요.');
            await planner.saveSettings({ reminderMinutes: enabled ? 1140 : null });
          })} />
      </Row>
      {state.reminderMinutes !== null && <TimeSetting key={'reminder-' + state.reminderMinutes} label="알림 시간"
        value={state.reminderMinutes} onSave={(reminderMinutes) => planner.saveSettings({ reminderMinutes })} />}
      <TimeSetting key={'start-' + state.quietStart} label="방해 금지 시작" value={state.quietStart}
        onSave={(quietStart) => planner.saveSettings({ quietStart })} />
      <TimeSetting key={'end-' + state.quietEnd} label="방해 금지 종료" value={state.quietEnd}
        onSave={(quietEnd) => planner.saveSettings({ quietEnd })} />
    </Card>
    <Button label="데이터 내보내기 · JSON 복사" secondary onPress={() => run(async () => {
      await Clipboard.setStringAsync(JSON.stringify(state, null, 2));
      Alert.alert('내보내기 완료', 'JSON 데이터를 클립보드에 복사했어요.');
    })} />
  </Page>;
}

function TimeSetting({ label, value, onSave }: {
  label: string; value: number; onSave: (minutes: number) => Promise<void>;
}) {
  const [text, setText] = useState(timeLabel(value));
  const [error, setError] = useState(false);
  return <>
    <Field label={label + ' (HH:MM)'} value={text} maxLength={5} onChangeText={(next) => { setText(next); setError(false); }} />
    {error && <ErrorText>00:00~23:59 사이의 시간을 입력해 주세요.</ErrorText>}
    {text !== timeLabel(value) && <Button label={label + ' 저장'} secondary onPress={() => {
      const minutes = parseTime(text);
      if (minutes === null) { setError(true); return; }
      run(() => onSave(minutes));
    }} />}
  </>;
}
