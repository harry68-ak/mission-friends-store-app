# 웹 ↔ 앱 경계 약속 (v1, 2026-12-24)

화면정의서 통화·메신저 v1.0의 `경계` 화면(S06·S08·S09)과 F3 결정을 코드로 옮긴 약속이다. 앱 코드: `lib/web/bridge.dart`, `lib/push/payload.dart`.
웹 저장소 쪽 코드: `src/lib/app/appBridge.ts`(약속 값·거르기), `src/components/app/AppBridge.tsx`(session·afterCall). 서버 입구는 docs/APP_PLAN.md 6장. 판이 바뀌면 `v`를 올리고 두 쪽을 함께 고친다.

## 1. 웹 → 앱

웹 화면은 `window.MFApp`이 있을 때만(=앱 안) 보낸다: `window.MFApp.postMessage(JSON.stringify({ v: 1, type, ... }))`.
앱은 모양이 틀린 말은 버린다. 입장권·비밀 값은 보내지 않는다.

| type | 언제 | 값 | 앱이 하는 일 |
|---|---|---|---|
| `session` | 페이지를 열 때마다 | `role`: `"student"` / `"volunteer"` / `null`(로그인 아님) | 역할 기억(문구 언어), 로그인이면 푸시 토큰 등록·첫 로그인 때 알림 권한 묻기 |
| `loggingOut` | 로그아웃하기 **직전** | — | 이 기기 푸시 토큰 지우기(쿠키가 살아 있을 때). 끝나면(실패해도) `tokensRemoved`를 보냄 — 웹은 그것을 최대 2.5초 기다렸다가 로그아웃 |
| `openCall` | S01 [수업 입장]·[다시 들어가기] | `classSessionId`(uuid), `partnerName`(12글자까지 보임), `startsAt`, `closesAt`(ISO, closes > starts) | S02 열기. 입장권은 앱이 `/api/call/token`으로 받음 |
| `closePanel` | S06 칸·S09 화면의 닫기 | — | 칸 닫기 |
| `reported` | 통화 중 신고(S09) 접수 | `classSessionId` | 통화를 끝냄(칸에 떠 있는 접수 화면 ③은 그대로) |
| `askPushState` | 앱 메뉴 알림 칸이 열림(2026-12-26) | — | 휴대폰의 이 앱 알림 허용 상태를 `pushState`로 답함 |
| `openNotificationSettings` | 앱 메뉴 알림 칸을 누름(2026-12-26) | — | 휴대폰의 이 앱 알림 설정을 엶(켜고 끄기는 휴대폰 설정에서) |

## 2. 앱 → 웹

`window.dispatchEvent(new CustomEvent('mf-app', { detail: { v: 1, type, ... } }))` — 웹은 `window.addEventListener('mf-app', e => ...)`.

| type | 값 | 웹이 하는 일 |
|---|---|---|
| `afterCall` | `classSessionId`, `action`: `record` / `home` / `help` / `reschedule` / `cantMake` / `word` / `report` | S08에서 고른 곳으로 이동(수업 기록 S12, 홈, 도움 요청 S13 "통화가 안 돼요", 일정 옮기기, 못 해요 S10, 오늘 한마디, 신고 S09). 경로는 웹이 정한다 |
| `tokensRemoved` | — | `loggingOut` 뒤 토큰 지우기를 마침 → 웹이 로그아웃을 이어 함(2.5초 안에 안 오면 그냥 이어 함) |
| `pushState` | `granted`(참/거짓) | 휴대폰 알림 허용 상태 — `askPushState`의 답, 앱이 앞으로 돌아올 때마다 다시 보냄(2026-12-26). 웹은 앱 안에서 웹푸시 스위치 대신 이 값을 보인다 |

## 3. 앱이 여는 웹 경로(새로 만들 웹 화면)

| 경로 | 화면 | 메모 |
|---|---|---|
| `/app/call-panel?session=<id>&tab=material\|message` | S06 [자료 \| 메시지] 칸 | 탭·새 메시지 점은 웹이 그림. 자료 = 그 수업 주차 Mission, 자기 역할 자료만, 글만. 메시지 = S14 그대로, [사진]은 통화 중만(수업당 10장). 방에 들어갈 때 앱이 미리 엶 |
| `/app/call-report?session=<id>` | 통화 중 S09 신고 | 접수되면 `reported`를 보냄 |

## 4. 서버 → 앱 푸시

| 종류 | 안드로이드(FCM) | 아이폰(APNs 직접) |
|---|---|---|
| 울림(통화) | **데이터 알림**(높은 우선순위) `{ v:"1", type:"ring", classSessionId, ringId(uuid), callerName, startsAt, closesAt, sentAt }` — 값은 모두 글자 | **VoIP 푸시** 같은 키(맨 위 단계) |
| 그 밖(메시지·수업 알림) | 알림 메시지, `android.notification.channel_id = "mf_message"`, data `{ v:"1", type:"open", path:"/..." }` | 일반 알림, 사용자 값 `{ v:"1", type:"open", path:"/..." }` |

- 울림에는 입장권·방 이름을 싣지 않는다. `ringId`는 울림마다 새로 — 휴대폰 통화 id로 쓴다.
- 보낸 지 60초가 넘은 울림·`closesAt`이 지난 울림은 띄우지 않는다(아이폰은 CallKit에 알린 뒤 바로 끝냄).
- `path`는 우리 웹 안 상대 경로만(`/`로 시작, `//`·역슬래시·제어 문자 없음, 300자까지). 아니면 앱은 무시한다.
