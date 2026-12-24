// 통화 화면 규칙 중 시험할 수 있는 것(화면정의서 S02~S08). LiveKit·화면과 떨어진 순수 함수만 둔다.
import '../app/strings.dart';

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
