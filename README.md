# 미션프랜즈 스토어 앱 (app.missionfriends)

Flutter 껍데기 + 웹 화면, 통화·울림은 Flutter. 계획·결정은 `docs/APP_PLAN.md`, 웹↔앱 약속은 `docs/WEB_APP_BRIDGE.md`.

- 자동 점검: `flutter analyze` · `flutter test` · `flutter build apk --debug`(안드로이드) — 아이폰은 코드매직 빌드가 첫 컴파일 확인.
- 빌드 값은 저장소 밖 파일로: `flutter run --dart-define-from-file=<저장소 밖>\app-test.json`(5장).
- 웹 저장소: `mission-friends`(브랜치 feature/call-app — 서버 입구 /api/call/*).
