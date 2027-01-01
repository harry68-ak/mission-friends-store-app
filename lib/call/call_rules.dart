// 통화 화면 규칙 중 시험할 수 있는 것(화면정의서 S02~S08). LiveKit·화면과 떨어진 순수 함수만 둔다.
import '../app/strings.dart';
import '../net/call_api.dart';

/// 통화 화면의 큰 상태.
enum CallPhase {
  /// S02 — 방에 들어가기 전
  preview,

  /// 입장권 받는 중·방에 들어가는 중
  joining,

  /// S04 — 나만 방에 있음(상대가 아직 안 옴)
  waiting,

  /// S05 — 둘 다 있음
  inCall,

  /// S07 — 상대가 있다가 나감
  partnerLeft,

  /// S07 — 내 연결이 끊겨 다시 잇는 중
  reconnecting,

  /// S07 — 다시 잇지 못함·들어가지 못함
  failed,

  /// S08 — 끝(나가기·방 닫힘)
  ended,
}

/// 상대가 방에 없을 때의 상태(🔄2026-12-29 기기 시험 — 상대가 나간 뒤 [기다리기]를 눌러도 화면이 그대로였고 다시 부를 수 없었다).
/// 함께 있었던 적이 없으면 S04 혼자 기다림. 함께 있다가 상대가 나가면 S07 "나갔어요" 카드 — 거기서 [기다리기]를 고르면(keptWaiting)
/// S04 혼자 기다림으로 돌아가 [부르기]가 나온다. 상대가 다시 들어오면 keptWaiting은 지워진다(다음에 또 나가면 카드가 다시 나옴).
CallPhase alonePhase({required bool everTogether, required bool keptWaiting}) =>
    everTogether && !keptWaiting ? CallPhase.partnerLeft : CallPhase.waiting;

/// 통화 화면 아래 안내 카드의 종류 — partnerLeft: [통화 마치기]·[기다리기] / alone: 혼자 기다림([부르기] 포함) / none: 카드 없음.
enum WaitingCard { none, partnerLeft, alone }

WaitingCard waitingCardOf(CallPhase phase) => switch (phase) {
      CallPhase.partnerLeft => WaitingCard.partnerLeft,
      CallPhase.waiting => WaitingCard.alone,
      _ => WaitingCard.none,
    };

/// 이 통화에서 내가 [부르기]로 실제로 보냈는가 — 한 번 보냈으면 그 통화 동안 계속 참(🔄2026-12-30 개발마스터).
bool rangByMeAfter(bool before, RingOutcome outcome) => before || outcome == RingOutcome.rung;

/// 혼자 기다림 카드 — [부르기]를 아직 누를 수 없을 때(서버가 알려 준 다음 시각 전)의 안내 줄(🔄2026-12-30 개발마스터).
/// "알림을 보냈어요"는 이 통화에서 내가 [부르기]로 실제로 보냈을 때만 — 서버의 2분 간격은 수업 처음의 자동 "상대 기다림 알림"으로도
/// 생기는데(누가 받았든), 그때는 내가 보낸 것이 아니다(2026-12-30 조사). 그 밖에는 남은 시간만. 2분 간격 규칙·서버는 그대로.
List<Txt> ringWaitLines({required bool rangThisCall, required String left}) => [
      if (rangThisCall) T.ringWaitReason,
      T.ringIn.fill({'남은': left}),
    ];

/// 끝나기 전 안내(S05 "끝나기 5분 전·1분 전 안내").
enum EndNotice { none, fiveMin, oneMin }

EndNotice endNoticeAt(DateTime now, DateTime closesAt) {
  final left = closesAt.toUtc().difference(now.toUtc());
  if (left <= Duration.zero) return EndNotice.none;
  if (left <= const Duration(minutes: 1)) return EndNotice.oneMin;
  if (left <= const Duration(minutes: 5)) return EndNotice.fiveMin;
  return EndNotice.none;
}

/// 통화 N분 — 둘이 함께 있던 시간을 모은 값(분, 내림). 화면 표시용이고, 기록(정산 근거)은 서버 웹훅이 맡는다(설계서 9장).
int talkMinutes(Duration together) => together.inMinutes;

/// 각자 자기 시간으로 보이는 시각 "19:10"(선생님 한국, 학생 태국 — 화면정의서 0장). 휴대폰 시간대가 다를 수 있어 정해진 시차로.
String clockOf(DateTime utc, Role role) {
  final local = utc.toUtc().add(Duration(hours: role == Role.student ? 7 : 9));
  return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}

/// 입장권 거절 화면 값 → 문구(서버 callRules TOKEN_SCREEN_OF의 값).
Txt deniedText(String? reason) => switch (reason) {
      'on_hold' => T.onHold,
      'too_early' => T.tooEarly,
      'too_late' => T.tooLate,
      _ => T.notAvailable,
    };

/// 마이크·카메라 권한에 따른 [들어가기](S02). 마이크가 막히면 들어갈 수 없다(허용 안내만), 카메라만 막히면 소리로만.
enum EnterMode { full, audioOnly, blocked }

EnterMode enterModeOf({required bool mic, required bool camera}) {
  if (!mic) return EnterMode.blocked;
  return camera ? EnterMode.full : EnterMode.audioOnly;
}

/// 앱이 앞으로 왔을 때 저절로 다시 들어갈지(🔄2027-01-01 — 운영 통화 09:11: 화면을 끈 채 부르기를 받아 들어가는 중에 앞으로 오자
/// "연결 중"을 "끊김"으로 보고 다시 들어가, 같은 사람이 두 번 입장(duplicateIdentity)해 끊겼다). 입장이 도는 중이면 기다린다.
bool rejoinOnResume({
  required bool hasRoom,
  required bool joining,
  required bool rejoining,
  required bool ending,
  required bool connected,
  required bool likelyDropped,
}) =>
    hasRoom && !joining && !rejoining && !ending && (!connected || likelyDropped);

/// 방이 끊긴 이유별로 할 일. serverClosed = 서버가 방을 닫음·내보냄(S08) / replaced = 같은 계정이 다른 곳에서 들어와 이 연결이 밀려남 —
/// 저절로 다시 들어가면 그쪽을 다시 밀어내 서로 끊기므로 S07 "연결이 안 돼요"에서 멈춘다([다시 시도]는 사람이 누름) / rejoin = 그 밖(연결이 끊김).
enum DisconnectAction { serverClosed, replaced, rejoin }

DisconnectAction disconnectActionOf(String? reason) => switch (reason) {
      'roomDeleted' || 'participantRemoved' => DisconnectAction.serverClosed,
      'duplicateIdentity' => DisconnectAction.replaced,
      _ => DisconnectAction.rejoin,
    };
