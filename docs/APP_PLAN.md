# 미션프랜즈 스토어 앱 — 본개발 계획·결정 (묶음 4, 2026-12-24 착수)

기준: 화면정의서 통화·메신저 v1.0(12/24 프리징, `mf-reports`), 부록 v1.3, 웹 저장소 `docs/CALL_PHASE2_DESIGN.md` 9·13·14·16장,
스파이크 저장소 `docs/SPIKE_PLAN.md` 8장(8-2 필수 1~29, 8-4 옮겨 쓸 코드 12줄, 8-5 통과 기준). 스파이크 코드는 복사하지 않고 규칙만 다시 만들었다.
정식 앱 식별자 `app.missionfriends`(안드로이드 패키지 = iOS Bundle ID, 확정·변경 불가).

## 1. 구조

```
lib/
  main.dart                시작(안드로이드만 Firebase), 앱 틀
  app/                     config(빌드 값) · strings(한·태 문구) · theme(웹 디자인 토큰과 같은 색) · coordinator(흐름 한 곳)
  web/                     home_shell(웹 화면 전체) · web_view(WebView 부품) · bridge(웹↔앱 약속 — WEB_APP_BRIDGE.md)
  net/                     api(같은 쿠키 저장소로 서버 부르기) · call_api(/api/call/token·ring·event)
  push/                    payload(푸시 모양·늦은 울림·켜질 때 정리) · push_service(토큰 등록·알림 누름)
  incoming/                ring_service(울림 띄우기·[받기]·소리 끔 사건·id로 끝내기)
  call/                    call_controller(LiveKit 통화) · call_rules(시험되는 규칙) · call_screen(S02~S08)
android/…/MainApplication.kt  깨우기 잠금 15초·알림 종류     MainActivity.kt  쿠키·바깥 주소·깨우기 잠금 통로
ios/Runner/AppDelegate.swift  VoIP→CallKit·일반 알림·쿠키·id로 끝내기·다시 걸기 무시
codemagic.yaml             iOS TestFlight 내부 시험 · 안드로이드 내부 테스트 aab(그 뒤 비공개 테스트)
```

## 2. F3 결정(2026-12-24 — 둘 다 되돌리기 쉬움, 추천안으로 진행)

**(a) 웹 화면을 앱 안에 띄우는 방법 = `webview_flutter`(Flutter 공식 패키지) 하나.** 전체 화면(웹 화면 전부)과 통화 중 칸(S06)이 같은 부품을 쓴다.
이유: 공식 패키지이고 스파이크에서 썼다. 쿠키 저장소가 기기 WebView 것이라 로그인이 유지된다. JS 통로(`MFApp`)·이동 막기·파일 고르기(안드로이드)·카메라 요청 거절을 지원한다.

**S06 [자료 | 메시지] 칸 = 웹으로 띄운다**(통화 화면 아래에서 올라오는 칸 안에 WebView). 이유:
- 화면정의서 S06 "메시지 탭: S14 대화방을 **그대로** 보여 줌". Flutter로 다시 그리면 대화방이 두 벌이 된다. 그러면 신고·사진·막힘 문구·첫 안내가 두 곳에서 어긋난다(CLAUDE.md 6항).
- 자료(Mission)도 이미 웹에 있다. 학생에게 선생님 전용 자료가 "데이터로도 가지 않게" 하는 규칙은 웹·서버 한 곳에서 지킨다.
- 같은 쿠키라 칸에서 따로 로그인하지 않는다. 방에 들어갈 때 미리 열어 둔다("미리 받아 둠").
- 되돌리기: 칸 하나만 바꾸면 된다(`call_screen.dart _panelView`). Flutter 쪽 통화 코드와는 경계 약속으로만 이어진다.
- 확인할 것(HYPOTHESIS): 통화 중 두 번째 WebView가 아이폰 통화 소리에 영향이 없는지, 통화 중 WebView에서 사진을 고를 때 카메라가 겹치지 않는지 → 기기 시험 목록.

**(b) Flutter 네이티브가 서버를 부를 때 로그인 = WebView와 같은 쿠키 저장소를 쓴다**(안드로이드 `CookieManager`, 아이폰 `WKHTTPCookieStore`).
보낼 때 그 저장소의 로그인 쿠키를 붙이고, 서버가 돌려준 `Set-Cookie`(로그인 유지 갱신, 웹 저장소 `src/proxy.ts`)를 다시 그 저장소에 넣는다. 웹 탭이 하나 더 있는 것과 같다. 이유:
- **서버를 바꾸지 않는다** — 걸리는 입구 8곳(설계서 9-1 목록) 모두 지금처럼 `getSessionUser`(쿠키)로 사람을 확인한다. 부분 적용 위험이 없다(CLAUDE.md 5항).
- 로그아웃·비밀번호 변경(토큰 iat 검사)·정지가 웹과 똑같이 앱 네이티브에도 걸린다. 따로 만든 앱 전용 열쇠가 없어서, 그 열쇠를 저장·취소하는 표·마이그레이션이 필요 없다.
- 다른 안과 비교:
  - 앱 전용 위임 토큰: 새 표, 취소 규칙, 서버 입구 8곳에 새 확인 갈래가 필요하다.
  - 세션 토큰을 앱에 복사: 갱신 열쇠가 두 곳에서 쓰여 갱신 충돌이 난다.
  - 웹 화면이 대신 부름: 잠긴 아이폰에서 [받기]하면 웹 화면이 없다.
- 되돌리기: `lib/net/api.dart`의 `CookieStore` 하나를 바꾸면 된다.
- 확인할 것(HYPOTHESIS, 기기 시험):
  - 잠긴 아이폰이 VoIP로 뒤에서 켜졌을 때 `WKHTTPCookieStore`를 읽을 수 있는지
  - 웹과 앱이 거의 같은 때 갱신하면 둘 다 로그인이 유지되는지(Supabase 갱신 열쇠 재사용 허용 시간 안)

## 3. 판(2026-12-24 설치, 공개 7일 이상 — 기준 12-17 이전, 정확한 판 고정)

| 이름 | 판 | 공개일 | 비고 |
|---|---|---|---|
| Flutter SDK | 3.50.1 (Dart 3.14.0) | 2026-11-18 | 스파이크와 같은 설치. 새 판 안내가 있지만 올리지 않음 |
| webview_flutter / _android / _wkwebview | 4.14.1 / 4.14.1 / 3.27.2 | 07-07 / 08-28 / 10-20 | |
| livekit_client | 2.15.0 | 12-04 | 스파이크 2.13.2보다 새 판(2.16.0은 12-22라 안 씀) |
| flutter_callkit_incoming | 3.1.6 | 09-22 | 스파이크와 같음 |
| firebase_core / firebase_messaging | 5.3.0 / 17.2.0 | 12-14 | 안드로이드만 씀 |
| permission_handler | 13.1.1 | 12-07 | 안드로이드 compileSdk 37 필요(그래서 37 — build.gradle.kts) |
| image_picker | 1.2.4 | 10-06 | 안드로이드 WebView 사진 고르기 |
| material_ui / flutter_lints | 1.14.0 / 6.0.0 | 12-14 / 2025-05-27 | |
| 하위 패키지 고정(dependency_overrides) | archive 4.7.1, dart_webrtc 1.9.0, image_picker_android 0.8.13+25 | | 잠긴 판이 7일 전(4.8.0 12-22, 1.9.1 12-21, +26 12-23). 고정 뒤 119개 모두 7일 지남 |

## 4. 화면·동작 요약(화면정의서와 같게 만든 것)

- S02: 카메라 미리보기, 마이크 표시, 끝나는 시각. 카메라가 막히면 소리로만 들어갈 수 있다. 마이크가 막히면 들어갈 수 없고 설정 열기만 보인다.
- S03:
  - 안드로이드 전체 화면 울림, 아이폰 CallKit.
  - 휴대폰 전화 화면에는 앱 이름 "미션프랜즈", 부른 사람 이름(12글자까지), "수업에 불러요"가 보인다.
  - [거절]·안 받음은 서버에 보내지 않는다. 놓친 울림 알림도 없다.
- S04:
  - 시작 전에는 [부르기]가 없고 "○○:○○이 되면 부를 수 있어요"가 보인다.
  - [부르기]는 서버 결과 값대로 안내한다.
  - 다 부르면 [일정 옮기기](선생님)·[도움 요청](학생).
- S05:
  - 상대 영상을 크게, 내 영상을 작게 보여 준다. 상대 카메라가 꺼지면 안내한다.
  - 연결이 약하면 안내하고, 끝나기 5분·1분 전에 안내한다.
- S06: 웹 칸, 반·전체 두 높이. 칸이 열려 있어도 이름·[신고]·끝나는 시각·음소거·카메라·나가기가 남는다.
- S07: 다시 연결하는 중, 연결이 안 돼요(해 볼 것 3가지·[다시 시도]·[일정 옮기기]/[이번 수업은 못 해요]·[도움 요청]), 상대가 나감(마치기·기다리기).
- S08:
  - 선생님: 통화 N분, 품질(선택), 기록 안내, [수업 기록 쓰기]·[나중에], 신고.
  - 학생: [오늘 한마디 남기기]·[홈으로].
  - 한 번도 이어지지 않음: 그때의 버튼.
  - 서버가 막아 끝남: S09 "신고받은 쪽" 문구(서버 화면 값 `on_hold`만 씀 — '신고'라는 말 없음).
- S11: 알림 종류는 둘이다. 안드로이드는 "수업 통화 울림"(울림 패키지)과 "메시지·수업 알림"(`mf_message`). 알림을 누르면 서버가 넣은 `path`를 연다.

## 5. 빌드 값(`--dart-define`, 저장소에 두지 않음)

`MF_WEB_URL`(https — 시험 빌드는 시험 DB에 붙은 주소만), 안드로이드 `MF_FB_API_KEY`·`MF_FB_APP_ID`·`MF_FB_SENDER_ID`·`MF_FB_PROJECT_ID`.
없으면 "연결할 주소가 없어요"만 보인다. Firebase 값이 없으면 안드로이드 푸시만 꺼진 채로 뜬다.

## 6. 웹 저장소에 만들 것(아직 없음 — 앱 쪽은 이 약속대로 만들어 둠)

1. 🔒**마이그레이션 필요 — 적용 전에 멈춤**: 앱 푸시 토큰 표 `app_push_tokens`(설계서 9-1 — 사람·기기 종류·토큰 종류 fcm/apns/voip·앱 판·마지막 등록). 입구는 두 개다.
   - `POST /api/app/push-token`: 쿠키로 사람 확인. 같은 토큰이면 주인을 바꾼다.
   - `POST /api/app/push-token/remove`: 토큰을 아는 기기만 지울 수 있다.
2. 알림 보내기에 앱 푸시 갈래를 더한다(웹 푸시는 웹 사용자에게 그대로).
   - FCM v1: 울림은 데이터 알림, 나머지는 `mf_message`.
   - APNs `.p8`: VoIP와 일반 알림. 키는 Sandbox & Production으로 만든다(스파이크 8-2 15번).
   - 보내기 전 점검: 토큰 모양, 크기 5120바이트, 키 서명(8-4).
   - 연결 오류만 재시도하고 애플 거절은 재시도하지 않는다.
   - 만료를 0으로 둘지는 스파이크 8-2 25번에서 정할 일로 남아 있다.
3. 웹 화면에 넣을 것: `MFApp` 말 보내기(session·loggingOut·openCall·closePanel·reported), `mf-app` 사건(afterCall) 받기. 새 화면은 `/app/call-panel`·`/app/call-report`(WEB_APP_BRIDGE.md 3장).
4. 통화 상태 입구(S02 "상대 상태 한 줄", S04 "늦는다는 예고·기다림 알림을 보냄"): 지금 앱은 웹이 넘긴 값과 LiveKit 참가자로만 안다.
5. B15 품질 평가 저장: 앱은 고르기만 하고 보내지 않는다.
6. 앱 기록 원격 남기기(스파이크 8-2 11번): 울림 받음·뜸·[받기]. 통화 사건 8종은 지금 `/api/call/event`로 간다.
7. 앱 판 확인(설계서 9-1).

## 7. 화면정의서와 다르게 정한 것·HYPOTHESIS(멈출 일 아님 — 되돌리기 쉬움)

- **잠긴 기기에서 [받기]**: 화면정의서 S03은 "[받기] → 앱 열림 → S02"이다. 잠긴 아이폰은 앱 화면을 열 수 없어 S02를 거칠 수 없다(S06 "잠긴 아이폰에서 전화 화면으로만 받은 경우").
  - 앱이 앞에 없을 때 받으면 **소리로만 바로 들어간다.** 카메라는 앱을 연 뒤 직접 켠다.
  - 미성년 학생의 카메라가 미리보기 없이 켜지지 않게 하려는 것이다.
- 마이크 권한 없이 받기(스파이크 8-2 28번): 앱이 앞에 있으면 S02의 "마이크를 쓸 수 없어 들어갈 수 없어요"를 보인다. 잠긴 기기면 들어가지 않는다. 상대에게 알리는 서버 갈래는 6장 4번과 함께 정한다.
- [부르기] 남은 횟수: 처음 누르기 전에는 숫자가 없다. 서버가 준 값만 쓴다 — B6 "3번"을 앱에 두지 않는다.
- 웹 화면의 카메라·마이크 요청은 거절한다(통화는 Flutter가 맡음).
- 아이폰은 Firebase를 쓰지 않는다(일반 알림도 APNs 직접). 장면(UIScene) 방식도 쓰지 않는다(스파이크에서 확인된 모양).
- 통화 N분(S08)은 화면 표시용이다(둘이 함께 있던 시간). 기록·정산 근거는 서버 웹훅이다.

## 8. 스파이크 8-4 옮겨 쓸 코드 12줄 → 본개발 위치

| 8-4 | 본개발 |
|---|---|
| 깨우기 잠금 15초 | `MainApplication.kt` — 시작 때 잡고, 울림이 뜨면(`showRing` → releaseWakeLock)·화면이 앞에 오면(`onResume`) 바로 풂(8-2 4번) |
| 꺼진 앱의 푸시 받기 | `push_service.dart onBackgroundMessage`(`vm:entry-point`), `main.dart` 등록 |
| 울림에 받은 시각 | `payload.dart toExtra receivedAt`, `AppDelegate.swift receivedAt` |
| 켜질 때 정리 규칙 | `payload.dart planCleanup`(시험 4건), `ring_service.dart cleanUpOnStart` — 아이폰도 id별로 끝냄(`endCallById` → `CXEndCallAction`) |
| 소리 끔 한 곳 | `call_controller.dart applyMute`·`toggleMute`, 휴대폰 화면 사건 → `coordinator._onRingMute` |
| 권한 확인·연결 표시·끝내기 | `call_controller.dart join`(권한은 S02), `setCallConnected`, 모든 끝나는 길에서 `_teardown` → `endPhoneCall` |
| 마이크 권한 미리 받기 | S02에서 마이크·카메라를 함께 묻는다. 첫 실행 권한 화면·홈 띠(8-2 17·28번)는 아직 없다 — 웹 홈 화면과 함께 할 일 |
| 아이폰 푸시 처리 순서 | `AppDelegate.swift pushRegistry` — 플러그인 없으면 예비 CallKit, normalHandle 1·아이콘 없음·최근 통화 안 남김, 늦은 울림은 알리고 바로 끝냄 |
| 다시 걸기 요청 무시 | `AppDelegate.swift application(_:continue:…)` |
| 기기 안 기록 | 넣지 않음 — 원격 기록(6장 6번)으로 |
| 보내기 전 점검 | 서버 쪽(6장 2번) |
| 만료·재시도 | 서버 쪽(6장 2번). 앱은 받는 쪽에서 60초 지난 울림을 거름 |

## 9. 개발마스터 준비물(`C:\Projects\mf-app-secrets` — 2026-12-24 폴더 없음)

1. **Firebase(안드로이드 FCM)**:
   - 정식 앱용 Firebase 프로젝트에 안드로이드 앱 `app.missionfriends`를 추가한다.
   - 앱 값 4개(API 키·App ID·Sender ID·Project ID)는 빌드용이고, 서비스 계정 키는 서버 보내기용이다.
   - 스파이크 Firebase를 다시 쓸지 새로 만들지 정해야 한다.
2. **애플**:
   - App ID `app.missionfriends`를 만들고 Push Notifications를 켠다.
   - App Store Connect에 앱을 만든다(TestFlight).
   - APNs 키(.p8, Sandbox & Production)와 Key ID·Team ID가 필요하다.
   - 배포 인증서 PL92Y5L3Y2·`codemagic-cert-key.pem`은 그대로 쓴다.
3. **구글 플레이**: Play Console 앱 `app.missionfriends`, 올리기 키(keystore — 코드매직 `mf_upload`, 백업 필수 — CLAUDE.md 10항), (나중) 서비스 계정 키.
4. **코드매직**:
   - 이 저장소를 연결한다. GitHub 새 저장소를 만들지는 **먼저 묻기**.
   - 변수 그룹 `ios_signing`·`mf_app_test`, 서명 `mf_upload`를 만든다.
5. **시험 웹 주소** `MF_WEB_URL`: `feature/call-app` 웹이 시험 DB·LiveKit 시험 프로젝트(mission-friends-call-test)에 붙어 뜨는 https 주소. 앱 안에서 열려야 하므로 Vercel 로그인 보호가 없어야 한다.

## 10. 기기 시험(마지막에 한 번 — 스파이크 8-5 전부 + 아래)

- 2장 HYPOTHESIS 4개(두 번째 WebView와 통화 소리, 통화 중 사진 고르기, 잠긴 아이폰 쿠키 읽기, 동시 갱신)
- 웹 로그인 → 앱을 완전히 껐다 켜도 로그인 유지(안드로이드·아이폰)
- 알림 누름 → 그 화면(메시지 → 대화방), 알림 종류 둘이 휴대폰 설정에 따로 보임
- 잠긴 기기 [받기] → 소리로만 들어감 → 앱을 열고 카메라 켜기
- 늦게 온 울림(보낸 지 60초 넘음)이 울리지 않음 — 아이폰은 잠깐 떴다 바로 꺼짐인지
- 통화 중 칸(반·전체)에서도 음소거·나가기가 되는지
