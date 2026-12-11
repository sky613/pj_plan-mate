# 아키텍처

## Expo 앱

실행 진입점은 `mobile/index.ts`입니다. `mobile/src/App.tsx`가 화면 전환과 앱 활성화 이벤트를 처리합니다. `mobile/src/domain/engine.ts`는 날짜, 가용 시간, 완료량만 받는 순수 TypeScript 일정 엔진입니다.

`mobile/src/data/store.ts`가 상태를 읽고 쓰는 작업을 직렬화합니다. 실행 로그, 계획 버전, XP 지급과 SQLite 상태 변경은 한 트랜잭션으로 저장합니다. 집중 타이머는 시작 시각과 일시 정지 누적 시간으로 경과를 구합니다. 앱 시작과 포그라운드 복귀 시 논리적 날짜를 비교합니다.

Expo Go에서 앱 JavaScript를 받으려면 최초 로딩 시 Metro 개발 서버에 연결되어야 합니다. 수동 목표 생성, 가용 시간 계산과 실행 기록 저장은 기기에서 처리합니다. 기기 알림은 `expo-notifications`를 사용합니다.

기존 Flutter 소스와 Dart 엔진은 전환 전 동작을 확인하기 위한 참조입니다.

## 서버

기존 `supabase/migrations/`, `supabase/seed.sql`, `supabase/functions/`를 사용합니다. 로컬에서 서버 소스를 실행하려면 Supabase CLI와 Docker가 필요합니다.

```powershell
supabase start
supabase functions serve --env-file .env
```

Expo의 AI 버튼은 `mobile/.env.local`에 Supabase HTTPS URL과 publishable key를 설정했을 때 표시됩니다. 사용자가 AI 생성을 승인하면 익명 세션을 준비하고 RLS로 보호된 목표 초안을 만든 뒤 기존 `generate-plan`을 호출합니다. 배치 엔진은 AI 응답을 작업으로 변환해 로컬에서 일정을 계산합니다.

- `generate-plan`의 HTTPS OpenAI 호환 endpoint, 모델, provider 키는 서버 환경에서 설정합니다. 로컬 개발 환경에서는 `LLM_PROVIDER=fake`로 템플릿 응답을 선택할 수 있습니다.
- `validate-plan-version`은 소유권, 버전 번호, 기준일, 일별 배치 한도를 확인하는 서버 소스입니다. 앱의 계획 업로드와 충돌 해결은 연결 작업이 남았습니다.
- `purchase-webhook`은 설정된 RevenueCat Authorization, App ID와 환경을 검증합니다. 클라이언트 결제와 권한 UI에는 development build와 실제 스토어 설정이 필요합니다.

Supabase Edge Function 비밀 변수는 저장소 루트의 `.env.example`을 참고합니다. Expo 클라이언트는 `mobile/.env.example`의 공개값만 사용합니다.
