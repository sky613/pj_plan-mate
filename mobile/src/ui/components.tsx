import type { PropsWithChildren } from 'react';
import { Pressable, ScrollView, StyleSheet, Text, TextInput, View, type TextInputProps } from 'react-native';
import type { GoalStatus, Schedule, Unit } from '../domain/engine';

export const palette = {
  paper: '#F8F7F2', surface: '#FFFFFF', ink: '#26332C', muted: '#536358',
  primary: '#375E49', tint: '#E8EFE6', border: '#D9E3D9', accent: '#EADCC6', danger: '#9B413C',
};

export const statusLabel: Record<GoalStatus, string> = {
  normal: '순조로움', caution: '주의', atRisk: '계획 조정 필요', overdue: '마감일 지남', completed: '목표 완료',
};
export const unitLabel: Record<Unit, string> = { minutes: '분', count: '개', pages: '쪽', checklist: '항목' };
export const weekdays = ['월', '화', '수', '목', '금', '토', '일'];
export const numberLabel = (number: number) => String(Math.round(number * 100) / 100);
export const timeLabel = (minutes: number) =>
  String(Math.floor(minutes / 60)).padStart(2, '0') + ':' + String(minutes % 60).padStart(2, '0');

export function parseTime(text: string): number | null {
  if (!/^\d{2}:\d{2}$/.test(text)) return null;
  const [hour, minute] = text.split(':').map(Number);
  return hour < 24 && minute < 60 ? hour * 60 + minute : null;
}

export function integer(text: string, minimum: number, maximum: number): number | null {
  const value = Number(text);
  return /^\d+$/.test(text.trim()) && Number.isSafeInteger(value) && value >= minimum && value <= maximum
    ? value : null;
}

export function Page({ children }: PropsWithChildren) {
  return <ScrollView style={styles.scroll} keyboardShouldPersistTaps="handled"
    contentContainerStyle={styles.scrollContent}>
    <View style={styles.column}>{children}</View>
  </ScrollView>;
}

export function Card({ children, tinted = false }: PropsWithChildren<{ tinted?: boolean }>) {
  return <View style={[styles.card, tinted && styles.tinted]}>{children}</View>;
}

export function Title({ children }: PropsWithChildren) {
  return <Text accessibilityRole="header" style={styles.title}>{children}</Text>;
}

export function Heading({ children }: PropsWithChildren) {
  return <Text accessibilityRole="header" style={styles.heading}>{children}</Text>;
}

export function Body({ children }: PropsWithChildren) {
  return <Text style={styles.body}>{children}</Text>;
}

export function Muted({ children }: PropsWithChildren) {
  return <Text style={styles.muted}>{children}</Text>;
}

export function ErrorText({ children }: PropsWithChildren) {
  return <Text accessibilityRole="alert" style={[styles.body, { color: palette.danger }]}>{children}</Text>;
}

export function Button({
  label, onPress, secondary = false, disabled = false,
}: { label: string; onPress: () => void; secondary?: boolean; disabled?: boolean }) {
  return <Pressable accessibilityRole="button" accessibilityState={{ disabled }}
    onPress={onPress} disabled={disabled}
    style={({ pressed }) => [styles.button, secondary && styles.secondary,
      disabled && styles.disabled, pressed && { opacity: 0.78 }]}>
    <Text style={[styles.buttonLabel, secondary && { color: palette.primary }]}>{label}</Text>
  </Pressable>;
}

export function Row({ children }: PropsWithChildren) {
  return <View style={styles.row}>{children}</View>;
}

export function Field({ label, ...props }: TextInputProps & { label: string }) {
  return <View style={styles.field}>
    <Text style={styles.label}>{label}</Text>
    <TextInput placeholderTextColor={palette.muted} accessibilityLabel={label}
      {...props} style={[styles.input, props.multiline && styles.multiline, props.style]} />
  </View>;
}

export function Choice({
  label, selected, onPress,
}: { label: string; selected: boolean; onPress: () => void }) {
  return <Pressable accessibilityRole="button" accessibilityState={{ selected }}
    onPress={onPress} style={[styles.chip, selected && { backgroundColor: palette.primary }]}>
    <Text style={[styles.label, selected && { color: '#fff' }]}>{label}</Text>
  </Pressable>;
}

export function Progress({ value, label }: { value: number; label: string }) {
  const percentage = Math.round(Math.max(0, Math.min(1, value)) * 100);
  return <View accessibilityRole="progressbar" accessibilityLabel={label}
    accessibilityValue={{ min: 0, max: 100, now: percentage }} style={styles.track}>
    <View style={[styles.fill, { width: percentage + '%' as `${number}%` }]} />
  </View>;
}

export function Summary({ plan }: { plan: Schedule }) {
  return <>
    <Heading>{statusLabel[plan.status]}</Heading>
    <Body>필수 작업 {plan.requiredRemaining}분 · 가용 {plan.available}분</Body>
    <Muted>부하율 {plan.loadRate === null ? '계산 불가' : plan.loadRate.toFixed(1) + '%'}</Muted>
    <Muted>배치하지 못한 필수 작업 {plan.unplacedRequired}분</Muted>
    {plan.unplacedOptional > 0 && <Muted>배치하지 못한 선택 작업 {plan.unplacedOptional}분</Muted>}
  </>;
}

export const styles = StyleSheet.create({
  scroll: { flex: 1, backgroundColor: palette.paper },
  scrollContent: { padding: 18, paddingBottom: 28, alignItems: 'center' },
  column: { width: '100%', maxWidth: 660, gap: 14 },
  card: { backgroundColor: palette.surface, borderColor: palette.border, borderWidth: 1,
    padding: 18, borderRadius: 20, gap: 9 },
  tinted: { backgroundColor: palette.tint },
  title: { fontSize: 29, color: palette.ink, fontWeight: '800', lineHeight: 37 },
  heading: { fontSize: 19, color: palette.ink, fontWeight: '700', lineHeight: 27 },
  body: { fontSize: 16, lineHeight: 24, color: palette.ink },
  muted: { fontSize: 14, lineHeight: 21, color: palette.muted },
  row: { flexDirection: 'row', alignItems: 'center', flexWrap: 'wrap', gap: 9 },
  button: { minHeight: 48, justifyContent: 'center', alignItems: 'center', paddingHorizontal: 16,
    paddingVertical: 10, borderRadius: 14, backgroundColor: palette.primary },
  buttonLabel: { color: '#fff', fontSize: 15, fontWeight: '700', textAlign: 'center' },
  secondary: { backgroundColor: palette.tint, borderColor: palette.border, borderWidth: 1 },
  disabled: { opacity: 0.45 },
  chip: { minHeight: 44, minWidth: 44, justifyContent: 'center', alignItems: 'center',
    paddingHorizontal: 13, paddingVertical: 8, borderRadius: 14, backgroundColor: palette.tint },
  field: { gap: 6 },
  label: { color: palette.ink, fontSize: 14, fontWeight: '600' },
  input: { borderColor: palette.border, borderWidth: 1, backgroundColor: palette.surface,
    borderRadius: 12, paddingHorizontal: 13, minHeight: 48, paddingVertical: 10,
    fontSize: 16, color: palette.ink },
  multiline: { minHeight: 90, textAlignVertical: 'top' },
  track: { height: 8, borderRadius: 8, overflow: 'hidden', backgroundColor: '#D6E0D5' },
  fill: { backgroundColor: palette.primary, height: '100%', borderRadius: 8 },
});
