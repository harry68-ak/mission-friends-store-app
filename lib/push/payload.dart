// 서버 → 앱 푸시의 모양(docs/WEB_APP_BRIDGE.md 4장). 안드로이드 FCM 데이터 값은 모두 글자로 온다.
//   울림(통화 알림 종류): { v:"1", type:"ring", classSessionId, ringId, callerName, startsAt, closesAt, sentAt }
//     — 입장권·방 이름은 싣지 않는다(스파이크 8-2 2번). [받기] 뒤 앱이 /api/call/token으로 받는다.
//   열기(메시지·통화 밖 알림): 알림 문구는 서버가 넣고, 데이터는 { v:"1", type:"open", path:"/웹 안 상대 경로" } — 누르면 그 화면(S11).
import '../web/bridge.dart';

/// 울림이 화면에 떠 있는 시간(휴대폰 전화 화면) — 이 시간이 지나면 놓친 통화가 된다.
const ringDuration = Duration(seconds: 30);

/// 보낸 지 이만큼 지난 울림은 띄우지 않는다(늦게 도착한 울림이 지난 수업에 울리지 않게 — 스파이크 8-2 25번).
/// 아이폰은 VoIP 푸시를 받으면 반드시 CallKit에 알려야 하므로 네이티브가 알린 뒤 바로 끝낸다(ios/Runner/AppDelegate.swift).
const ringMaxAge = Duration(seconds: 60);

/// 앱이 켜질 때 정리: 받지 않은 울림은 울린 지 이만큼 지나면 끝낸다(울림 30초 + 여유 — 스파이크 8-4 "켜질 때 정리 규칙").
const ringCleanupAge = Duration(seconds: 45);

class RingPayload {
  const RingPayload({
    required this.classSessionId,
    required this.ringId,
    required this.callerName,
    required this.startsAt,
    required this.closesAt,
    required this.sentAt,
  });

  final String classSessionId;

  /// 울림 하나의 id — 휴대폰 통화 id로 쓴다(같은 울림이 두 번 와도 한 번만).
  final String ringId;
  final String callerName;
  final DateTime startsAt;
  final DateTime closesAt;
  final DateTime sentAt;

  Map<String, Object?> toExtra({required DateTime receivedAt}) => {
        'classSessionId': classSessionId,
        'callerName': callerName,
        'startsAt': startsAt.toIso8601String(),
        'closesAt': closesAt.toIso8601String(),
        'sentAt': sentAt.toIso8601String(),
        'receivedAt': receivedAt.toUtc().toIso8601String(),
      };

  /// 울림 extra(앱이 넣은 값)에서 다시 읽는다 — 켜질 때 정리·[받기] 처리에서.
  static RingPayload? fromExtra(String ringId, Map<Object?, Object?>? extra) {
    if (extra == null) return null;
    return parseRing({...extra.map((k, v) => MapEntry('$k', v)), 'v': '1', 'type': 'ring', 'ringId': ringId});
  }
}

RingPayload? parseRing(Map<String, Object?> data) {
  if ('${data['v']}' != '1' || data['type'] != 'ring') return null;
  final id = uuidOf(data['classSessionId']);
  final ringId = uuidOf(data['ringId']);
  final name = nameOf(data['callerName']);
  final starts = timeOf(data['startsAt']);
  final closes = timeOf(data['closesAt']);
  final sent = timeOf(data['sentAt']);
  if (id == null || ringId == null || name == null || starts == null || closes == null || sent == null) return null;
  if (!closes.isAfter(starts)) return null;
  return RingPayload(classSessionId: id, ringId: ringId, callerName: name, startsAt: starts, closesAt: closes, sentAt: sent);
}

/// 지금 띄워도 되는 울림인가 — 너무 늦게 왔거나(ringMaxAge), 방이 이미 닫힐 시각이면 띄우지 않는다.
/// 기기 시계가 몇 초 빠르거나 느릴 수 있어 "미래에 보냄"은 30초까지 받아 준다(스파이크 8-6 7번: PC·기기 시계 차이).
bool ringIsFresh(RingPayload p, DateTime now) {
  final age = now.toUtc().difference(p.sentAt);
  if (age > ringMaxAge || age < const Duration(seconds: -30)) return false;
  return now.toUtc().isBefore(p.closesAt);
}

/// 알림 묶음 이름(서버 noticeCollapseKey — 새 메시지는 "msg-팀번호"). 앱이 앞에 있을 때 안드로이드 위쪽 알림을 같은 대화방이면 바꾼다(2026-12-27).
String? noticeTagOf(Map<String, Object?> data) {
  final t = data['tag'];
  return t is String && RegExp(r'^[a-z0-9-]{1,64}$').hasMatch(t) ? t : null;
}

/// 알림을 눌렀을 때 열 웹 경로. 모양이 틀리면 null(홈을 연다).
String? openPathOf(Map<String, Object?> data) {
  if ('${data['v']}' != '1' || data['type'] != 'open') return null;
  return safePathOf(data['path']);
}

/// 휴대폰에 남아 있는 통화 하나(울림 패키지 activeCalls).
class ActiveCall {
  const ActiveCall({required this.id, required this.accepted, required this.receivedAt, required this.ring});
  final String id;
  final bool accepted;
  final DateTime? receivedAt;
  final RingPayload? ring;
}

class CleanupPlan {
  const CleanupPlan({required this.join, required this.end, required this.keep});

  /// 받았고 들어갈 정보가 있는 통화 — 꺼진 상태에서 [받기]로 켜지면 받기 사건을 놓칠 수 있어 여기서 들어간다.
  final ActiveCall? join;

  /// 끝낼 통화(받았는데 들어갈 수 없음·울린 시각 모름·울린 지 45초 지남)
  final List<ActiveCall> end;

  /// 그대로 둘 통화(방금 온 울림 — 스파이크 12-05 아이패드: 정리가 방금 뜬 울림을 끝낸 문제)
  final List<ActiveCall> keep;
}

/// 앱이 켜질 때 남은 통화 정리 규칙(스파이크 8-4 "켜질 때 정리 규칙"·8-2 1·24번). 모든 통화를 한꺼번에 끝내지(endAllCalls) 않는다.
CleanupPlan planCleanup(List<ActiveCall> calls, DateTime now, {String? inCallId}) {
  ActiveCall? join;
  final end = <ActiveCall>[];
  final keep = <ActiveCall>[];
  for (final c in calls) {
    if (inCallId != null && c.id.toLowerCase() == inCallId.toLowerCase()) {
      keep.add(c);
      continue;
    }
    if (c.accepted && c.ring != null && join == null && now.toUtc().isBefore(c.ring!.closesAt)) {
      join = c;
      continue;
    }
    final t = c.receivedAt;
    final age = t == null ? null : now.toUtc().difference(t.toUtc());
    if (c.accepted || age == null || age > ringCleanupAge) {
      end.add(c);
    } else {
      keep.add(c);
    }
  }
  return CleanupPlan(join: join, end: end, keep: keep);
}
