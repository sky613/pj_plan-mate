# 개발 현황

## Expo 전환

- `mobile/`에 Expo SDK 58 앱과 한국어 홈, 계획, 분석, 메이트, 설정 탭을 작성했습니다.
- Flutter의 일정 로직을 순수 TypeScript로 옮겼습니다. 수동·템플릿 목표 생성, 계획 승인, 타이머, 실행·미실행 기록, 자동 이월, 복구 대안과 승인 대기를 Expo에서 연결했습니다.
- Expo SQLite에 실행 로그, 버전, 타이머와 XP 원장을 저장합니다. 기존 목표 템플릿 파일을 Metro에서 직접 읽습니다.
- 기기 알림, 완료 회고와 JSON 내보내기 경로를 구현했습니다.
- Flutter와 Dart 코드는 전환 전 동작의 참조로 보존했습니다.

## Supabase

- 기존 SQL migration, RLS, seed와 Edge Functions를 재사용합니다. Expo에서 공개 Supabase 설정이 있을 때 게스트 세션과 기존 `generate-plan` 호출 경로가 활성화됩니다.
- 실제 Supabase 프로젝트와 AI provider에 연결하거나 원격 리소스를 변경하지 않았습니다.
- 남은 항목은 계정 연결, 양방향 동기화와 충돌 처리, FCM 보고서, 스프라이트와 아이템, RevenueCat 구매 UI·구매 복원·권한 조회, Sentry 연결입니다.

## 검증

- `npm run typecheck`가 통과했습니다.
- `expo export --platform android`에서 Android용 JavaScript 번들을 생성했습니다.
- Metro를 Expo Go 모드로 시작하고 LAN 주소에서 SDK 58 매니페스트가 응답하는 것을 확인했습니다.
- 테스트와 APK 빌드는 요청에 따라 생략했습니다.
- 실기기 앱 실행과 Supabase 실연결은 확인하지 않았습니다.
