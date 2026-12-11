import { useState } from 'react';
import { Alert, Modal } from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';
import templates from '../../../assets/templates/goals.json';
import { addDays, isLogicalDate, schedule, type Task, type Unit } from '../domain/engine';
import type { Goal } from '../domain/model';
import { id, planner } from '../data/store';
import { aiConfigured, generatePlan } from '../data/aiPlan';
import {
  Body, Button, Card, Choice, ErrorText, Field, Heading, integer, Muted, Page,
  palette, Progress, Row, Summary, Title, unitLabel, weekdays,
} from './components';

const categories = ['자격증', '시험', '취업', '이직', '개발', '사이드 프로젝트', '외국어', '독서', '자기계발', '사용자 정의'];
const steps = ['목표', '마감일과 완료 기준', '가용 시간', '현재 진행 수준', '작업과 계획'];
const units: Unit[] = ['minutes', 'count', 'pages', 'checklist'];

export default function GoalWizard({ today, onFinish }: { today: string; onFinish: () => void }) {
  const [step, setStep] = useState(0);
  const [goalId] = useState(() => id());
  const [title, setTitle] = useState('');
  const [category, setCategory] = useState(categories[0]);
  const [deadline, setDeadline] = useState(addDays(today, 30));
  const [criteria, setCriteria] = useState('');
  const [description, setDescription] = useState('');
  const [weekly, setWeekly] = useState<string[]>(weekdays.map((_, index) => index < 5 ? '60' : '0'));
  const [exceptions, setExceptions] = useState<Record<string, number>>({});
  const [exceptionDate, setExceptionDate] = useState('');
  const [tasks, setTasks] = useState<Task[]>([]);
  const [editing, setEditing] = useState<number | null>(null);
  const [error, setError] = useState('');
  const [saving, setSaving] = useState(false);
  const [generating, setGenerating] = useState(false);
  const [aiNotes, setAiNotes] = useState<string[]>([]);
  const calendar = { weekly: Object.fromEntries(weekly.map((value, index) => [index + 1, Number(value)])), exceptions };
  const plan = step === 4 && tasks.length > 0 && isLogicalDate(deadline) ? schedule({
    today, startDate: today, deadline, calendar, tasks, minBlockMinutes: 15,
    todayUsedMinutes: 0, todaySkipped: new Set(), quantities: new Map(),
  }) : null;

  function next() {
    let problem = '';
    if (step === 0 && !title.trim()) problem = '목표 이름을 입력해 주세요.';
    if (step === 1 && (!isLogicalDate(deadline) || deadline < today || !criteria.trim())) {
      problem = '오늘 이후의 마감일과 구체적인 완료 기준을 입력해 주세요.';
    }
    if (step === 2 && weekly.some((minutes) => integer(minutes, 0, 1440) === null)) {
      problem = '요일별 가용 시간은 0~1440분으로 입력해 주세요.';
    }
    setError(problem);
    if (!problem) setStep(step + 1);
  }

  function addException() {
    if (!isLogicalDate(exceptionDate) || exceptionDate < today || exceptionDate > deadline) {
      setError('목표 기간 내의 날짜를 YYYY-MM-DD 형식으로 입력해 주세요.');
      return;
    }
    setExceptions({ ...exceptions, [exceptionDate]: 0 });
    setError('');
    setExceptionDate('');
  }

  function useTemplate() {
    const alias = category === '이직' ? '취업' : category === '사이드 프로젝트' ? '개발' : category;
    const byCategory = templates as Record<string, (string | number)[][]>;
    const rows = byCategory[alias] ?? byCategory['자기계발'];
    setTasks(rows.map(([name, minutes], sortOrder) => ({
      id: id(), title: String(name), estimatedMinutes: Number(minutes), targetQuantity: Number(minutes),
      priority: 'required', splittable: true, sortOrder, dependsOn: [], unit: 'minutes',
    })));
    setAiNotes([]);
  }

  function draft(): Goal {
    return {
      id: goalId, title: title.trim(), category, description: description.trim(), criteria: criteria.trim(),
      startDate: today, deadline, calendar, tasks, paused: false,
    };
  }

  async function loadAi() {
    setGenerating(true);
    setError('');
    try {
      const rawGoal = draft();
      const generated = await generatePlan(rawGoal);
      schedule({
        today, startDate: today, deadline, calendar, tasks: generated.tasks, minBlockMinutes: 15,
        todayUsedMinutes: 0, todaySkipped: new Set(), quantities: new Map(),
      });
      setTasks(generated.tasks);
      setAiNotes([
        ...(generated.fake ? ['서버 개발용 템플릿으로 생성했어요.'] : []),
        ...generated.titles,
        ...generated.notes,
      ]);
    } catch (problem) {
      setError(problem instanceof Error ? problem.message : '계획을 생성하지 못했어요.');
    } finally {
      setGenerating(false);
    }
  }

  async function submit() {
    if (saving || !plan || !tasks.some((task) => task.priority === 'required')) return;
    setSaving(true);
    setError('');
    try {
      await planner.createGoal(draft());
      onFinish();
    } catch (problem) {
      setError(problem instanceof Error ? problem.message : '목표를 저장하지 못했어요.');
      setSaving(false);
    }
  }

  return <Page>
    <Title>{steps[step]}</Title>
    <Progress value={(step + 1) / steps.length} label="목표 만들기 진행 단계" />
    {step === 0 && <>
      <Field label="목표 이름" value={title} onChangeText={setTitle} maxLength={80} />
      <Heading>카테고리</Heading>
      <Row>{categories.map((item) =>
        <Choice key={item} label={item} selected={item === category} onPress={() => setCategory(item)} />)}</Row>
    </>}
    {step === 1 && <>
      <Field label="마감일 (YYYY-MM-DD)" value={deadline} onChangeText={setDeadline}
        maxLength={10} autoCorrect={false} autoCapitalize="none" />
      <Field label="완료 기준" value={criteria} onChangeText={setCriteria} maxLength={1600}
        multiline placeholder="예) 기출문제 5회분을 풀고 오답 정리하기" />
    </>}
    {step === 2 && <>
      <Body>0분인 요일은 휴식일로 설정돼요.</Body>
      {weekdays.map((day, index) => <Field key={day} label={day + '요일 가용 시간 (분)'}
        value={weekly[index]} keyboardType="number-pad" maxLength={4}
        onChangeText={(text) => setWeekly((current) => current.map((value, i) => i === index ? text : value))} />)}
      {Object.keys(exceptions).sort().map((date) => <Row key={date}><Body>{date} 휴식일</Body>
        <Button label="삭제" secondary onPress={() => setExceptions((current) =>
          Object.fromEntries(Object.entries(current).filter(([key]) => key !== date)))} /></Row>)}
      <Field label="제외할 날짜 (YYYY-MM-DD)" maxLength={10} value={exceptionDate} onChangeText={setExceptionDate} />
      <Button label="휴식일 추가" secondary onPress={addException} />
    </>}
    {step === 3 && <Field label="현재 진행 수준 (선택)" multiline value={description}
      maxLength={2000} onChangeText={setDescription} placeholder="이미 끝낸 부분이나 남은 과정을 적어두세요." />}
    {step === 4 && <>
      {tasks.length === 0 && <Button label="카테고리 템플릿 사용" secondary disabled={generating} onPress={useTemplate} />}
      {aiConfigured && <Button label={generating ? '계획 생성 중' : 'AI로 작업 생성'} secondary disabled={generating || saving}
        onPress={() => Alert.alert('AI 작업을 생성할까요?',
          '목표 초안을 Supabase에 저장하고 목표 정보와 현재 진행 수준을 설정된 AI 서비스에 보냅니다. 생성한 작업은 현재 목록을 대체해요.', [
            { text: '취소', style: 'cancel' }, { text: '생성', onPress: () => void loadAi() },
          ])} />}
      {aiNotes.map((note, index) => <Muted key={index}>{note}</Muted>)}
      {tasks.map((task, index) => <Card key={task.id}>
        <Heading>{task.title}</Heading>
        <Muted>{task.estimatedMinutes}분 · {task.priority === 'required' ? '필수' : '선택'}</Muted>
        <Row><Button label="편집" secondary disabled={generating} onPress={() => setEditing(index)} />
          <Button label="삭제" secondary disabled={generating} onPress={() => setTasks((current) =>
            current.filter((item) => item.id !== task.id).map((item) =>
              ({ ...item, dependsOn: item.dependsOn.filter((parent) => parent !== task.id) })))} /></Row>
      </Card>)}
      <Button label="작업 추가" secondary disabled={generating} onPress={() => setEditing(tasks.length)} />
      {plan && <Card tinted><Summary plan={plan} /></Card>}
      {plan?.blocks.slice(0, 20).map((block) => <Muted key={block.date + block.taskId}>
        {block.date} · {tasks.find((task) => task.id === block.taskId)?.title} · {block.minutes}분
      </Muted>)}
      {(plan?.blocks.length ?? 0) > 20 && <Muted>계획을 승인한 뒤 계획 탭에서 전체 일정을 볼 수 있어요.</Muted>}
    </>}
    {error !== '' && <ErrorText>{error}</ErrorText>}
    <Row>
      {step > 0 && <Button label="이전" secondary disabled={saving || generating}
        onPress={() => { setStep(step - 1); setError(''); }} />}
      {step < 4 ? <Button label="다음" onPress={next} /> : <Button label={saving ? '저장 중' : '계획 승인 · 목표 시작'}
        disabled={saving || generating || !tasks.some((task) => task.priority === 'required')} onPress={() => void submit()} />}
    </Row>
    {editing !== null && <Modal animationType="slide" onRequestClose={() => setEditing(null)}>
      <SafeAreaView style={{ flex: 1, backgroundColor: palette.paper }}>
        <TaskEditor task={tasks[editing]} order={editing} onClose={() => setEditing(null)} onSave={(task) => {
          setTasks((current) => current[editing] ? current.map((item, index) => index === editing ? task : item) : [...current, task]);
          setEditing(null);
        }} />
      </SafeAreaView>
    </Modal>}
  </Page>;
}

function TaskEditor({ task, order, onSave, onClose }: {
  task?: Task; order: number; onSave: (task: Task) => void; onClose: () => void;
}) {
  const [title, setTitle] = useState(task?.title ?? '');
  const [minutes, setMinutes] = useState(String(task?.estimatedMinutes ?? 30));
  const [quantity, setQuantity] = useState(String(task?.targetQuantity ?? 1));
  const [unit, setUnit] = useState(task?.unit ?? 'minutes');
  const [required, setRequired] = useState(task?.priority !== 'optional');
  const [splittable, setSplittable] = useState(task?.splittable ?? true);
  const [error, setError] = useState('');
  function save() {
    const duration = integer(minutes, 1, 525600);
    const target = unit === 'minutes' ? duration : Number(quantity);
    if (!title.trim() || duration === null || target === null || !Number.isFinite(target) || target <= 0 || target > 100_000_000) {
      setError('작업 이름, 예상 시간과 목표 수량을 확인해 주세요.');
      return;
    }
    onSave({ id: task?.id ?? id(), title: title.trim(), estimatedMinutes: duration, targetQuantity: target,
      priority: required ? 'required' : 'optional', splittable, sortOrder: order, dependsOn: task?.dependsOn ?? [], unit });
  }
  return <Page>
    <Title>작업 편집</Title>
    <Field label="작업 이름" value={title} onChangeText={setTitle} maxLength={120} />
    <Field label="예상 소요 시간 (분)" value={minutes} onChangeText={setMinutes} keyboardType="number-pad" />
    <Heading>완료 단위</Heading>
    <Row>{units.map((item) => <Choice key={item} label={unitLabel[item]} selected={item === unit} onPress={() => setUnit(item)} />)}</Row>
    {unit !== 'minutes' && <Field label="목표 수량" value={quantity} onChangeText={setQuantity} keyboardType="decimal-pad" />}
    <Row>
      <Choice label="필수 작업" selected={required} onPress={() => setRequired(!required)} />
      <Choice label="여러 날로 분할" selected={splittable} onPress={() => setSplittable(!splittable)} />
    </Row>
    {error !== '' && <ErrorText>{error}</ErrorText>}
      <Row><Button label="저장" onPress={save} /><Button label="취소" secondary onPress={onClose} /></Row>
  </Page>;
}
