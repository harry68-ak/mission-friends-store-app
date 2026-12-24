// 통화 서버 입구(웹 저장소 feature/call-app src/app/api/call/*). 응답 모양은 그쪽 route.ts 머리말과 같다(2026-12-24 확인).
//   POST /api/call/token { classSessionId } → 200 { serverUrl, token, roomName } / 401 / 403 { error, reason? } / 503 / 500
//   POST /api/call/ring  { classSessionId } → 200 { result, remaining } / 401 / 403 / 503 / 500
//   POST /api/call/event { classSessionId, eventType, occurredAt, clientEventId, detail } → 200 { ok, duplicate }
// 입장권은 [받기]·[들어가기] 뒤에만 서버에서 받는다 — 푸시에 싣지 않는다(스파이크 8-2 2번). 입장권은 기록·화면에 찍지 않는다.
import 'dart:math';

import 'api.dart';

sealed class TokenResult {
  const TokenResult();
}

class TokenOk extends TokenResult {
  const TokenOk({required this.serverUrl, required this.token, required this.roomName});
  final String serverUrl;
  final String token;
  final String roomName;
}

/// 들어갈 수 없음. reason = 서버 화면 값(on_hold·team_inactive·cancelled·too_early·too_late) 또는 null(이유 없음).
class TokenDenied extends TokenResult {
  const TokenDenied(this.reason);
  final String? reason;
}

class TokenUnauthorized extends TokenResult {
  const TokenUnauthorized();
}

/// 서버에 닿지 못했거나(0) 서버 오류(5xx·모양이 틀림). 다시 시도할 수 있다.
class TokenFailed extends TokenResult {
  const TokenFailed(this.status);
  final int status;
}

TokenResult tokenResultOf(ApiResult r) {
  if (r.ok) {
    final b = r.body;
    final url = b?['serverUrl'], token = b?['token'], room = b?['roomName'];
    if (url is String && url.startsWith('wss://') && token is String && token.isNotEmpty && room is String && room.isNotEmpty) {
      return TokenOk(serverUrl: url, token: token, roomName: room);
    }
    return TokenFailed(r.status);
  }
  if (r.unauthorized) return const TokenUnauthorized();
  if (r.status == 403) return TokenDenied(r.deniedReason);
  return TokenFailed(r.status);
}

/// [부르기] 결과(서버 RING_SCREEN_RESULTS와 같은 값).
enum RingOutcome { rung, unavailable, notYet, notInRoom, calleeHere, limit, wait, failed }

class RingResult {
  const RingResult(this.outcome, this.remaining);
  final RingOutcome outcome;
  final int? remaining;
}

const _ringOutcomes = {
  'rung': RingOutcome.rung,
  'unavailable': RingOutcome.unavailable,
  'not_yet': RingOutcome.notYet,
  'not_in_room': RingOutcome.notInRoom,
  'callee_here': RingOutcome.calleeHere,
  'limit': RingOutcome.limit,
  'wait': RingOutcome.wait,
};

RingResult ringResultOf(ApiResult r) {
  if (r.status == 403) return const RingResult(RingOutcome.unavailable, null);
  if (!r.ok) return const RingResult(RingOutcome.failed, null);
  final o = _ringOutcomes[r.body?['result']];
  final n = r.body?['remaining'];
  if (o == null || n is! int || n < 0) return const RingResult(RingOutcome.failed, null);
  return RingResult(o, n);
}

/// 서버가 받는 앱 사건 8종(웹 저장소 callRules.APP_EVENT_TYPES).
enum CallEvent { joinAttempt, joined, joinFailed, reconnecting, reconnected, left, backgrounded, foregrounded }

String eventTypeOf(CallEvent e) => switch (e) {
      CallEvent.joinAttempt => 'join_attempt',
      CallEvent.joined => 'joined',
      CallEvent.joinFailed => 'join_failed',
      CallEvent.reconnecting => 'reconnecting',
      CallEvent.reconnected => 'reconnected',
      CallEvent.left => 'left',
      CallEvent.backgrounded => 'backgrounded',
      CallEvent.foregrounded => 'foregrounded',
    };

String uuidV4([Random? rnd]) {
  final r = rnd ?? Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

class CallApi {
  CallApi(this._api);
  final Api _api;

  Future<TokenResult> token(String classSessionId) async =>
      tokenResultOf(await _api.post('/api/call/token', {'classSessionId': classSessionId}));

  Future<RingResult> ring(String classSessionId) async => ringResultOf(await _api.post('/api/call/ring', {'classSessionId': classSessionId}));

  /// 기록 실패가 통화를 막지 않는다(서버 설계 5-2) — 결과를 기다리지 않아도 된다. detail은 서버가 허용한 키만(짧은 코드·숫자).
  Future<void> event(String classSessionId, CallEvent e, [Map<String, Object> detail = const {}]) async {
    await _api.post('/api/call/event', {
      'classSessionId': classSessionId,
      'eventType': eventTypeOf(e),
      'occurredAt': DateTime.now().toUtc().toIso8601String(),
      'clientEventId': uuidV4(),
      'detail': {'platform': _platform, ...detail},
    });
  }

  static String _platform = 'unknown';
  static set platform(String p) => _platform = p;
}
