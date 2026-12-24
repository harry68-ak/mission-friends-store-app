import 'package:flutter_test/flutter_test.dart';
import 'package:missionfriends/app/config.dart';
import 'package:missionfriends/app/strings.dart';
import 'package:missionfriends/call/call_rules.dart';
import 'package:missionfriends/net/api.dart';
import 'package:missionfriends/net/call_api.dart';
import 'package:missionfriends/web/web_view.dart';

void main() {
  test('endNoticeAt — 5분 전·1분 전', () {
    final close = DateTime.utc(2026, 12, 24, 14);
    expect(endNoticeAt(close.subtract(const Duration(minutes: 6)), close), EndNotice.none);
    expect(endNoticeAt(close.subtract(const Duration(minutes: 5)), close), EndNotice.fiveMin);
    expect(endNoticeAt(close.subtract(const Duration(seconds: 61)), close), EndNotice.fiveMin);
    expect(endNoticeAt(close.subtract(const Duration(minutes: 1)), close), EndNotice.oneMin);
    expect(endNoticeAt(close, close), EndNotice.none);
  });

  test('clockOf — 선생님 한국, 학생 태국', () {
    final t = DateTime.utc(2026, 12, 24, 12, 5);
    expect(clockOf(t, Role.volunteer), '21:05');
    expect(clockOf(t, Role.student), '19:05');
  });

  test('enterModeOf — 마이크가 막히면 들어갈 수 없음, 카메라만 막히면 소리로만', () {
    expect(enterModeOf(mic: true, camera: true), EnterMode.full);
    expect(enterModeOf(mic: true, camera: false), EnterMode.audioOnly);
    expect(enterModeOf(mic: false, camera: true), EnterMode.blocked);
  });

  test('Txt — 학생은 한·태 병기, 선생님은 한국어만, 자리 채우기', () {
    const x = Txt('{이름} 안녕', '{이름} สวัสดี');
    expect(x.fill({'이름': '민트'}).forRole(Role.student), '민트 안녕\n민트 สวัสดี');
    expect(x.fill({'이름': '민트'}).forRole(Role.volunteer), '민트 안녕');
    expect(const Txt('한', '').forRole(Role.student), '한');
  });

  group('tokenResultOf — 서버 /api/call/token 응답', () {
    test('200 — wss 주소·토큰·방 이름이 다 있어야', () {
      final ok = tokenResultOf(const ApiResult(200, {'serverUrl': 'wss://x.livekit.cloud', 'token': 't', 'roomName': 'r'}));
      expect(ok, isA<TokenOk>());
      expect(tokenResultOf(const ApiResult(200, {'serverUrl': 'https://x', 'token': 't', 'roomName': 'r'})), isA<TokenFailed>());
      expect(tokenResultOf(const ApiResult(200, {'serverUrl': 'wss://x', 'token': '', 'roomName': 'r'})), isA<TokenFailed>());
      expect(tokenResultOf(const ApiResult(200, null)), isA<TokenFailed>());
    });
    test('401 · 403(이유 있음·없음) · 503 · 연결 실패', () {
      expect(tokenResultOf(const ApiResult(401, {'error': 'unauthorized'})), isA<TokenUnauthorized>());
      expect((tokenResultOf(const ApiResult(403, {'error': 'denied', 'reason': 'on_hold'})) as TokenDenied).reason, 'on_hold');
      expect((tokenResultOf(const ApiResult(403, {'error': 'denied'})) as TokenDenied).reason, isNull);
      expect((tokenResultOf(const ApiResult(503, {'error': 'call_disabled'})) as TokenFailed).status, 503);
      expect((tokenResultOf(const ApiResult(0, null)) as TokenFailed).status, 0);
    });
    test('거절 문구 — 막힘은 중립 문구(신고라는 말 없음)', () {
      expect(deniedText('on_hold'), T.onHold);
      expect(deniedText('on_hold').ko.contains('신고'), isFalse);
      expect(deniedText('too_early'), T.tooEarly);
      expect(deniedText(null), T.notAvailable);
      expect(deniedText('team_inactive'), T.notAvailable);
    });
  });

  test('ringResultOf — 서버 [부르기] 화면 값', () {
    final r = ringResultOf(const ApiResult(200, {'result': 'rung', 'remaining': 2}));
    expect(r.outcome, RingOutcome.rung);
    expect(r.remaining, 2);
    expect(ringResultOf(const ApiResult(200, {'result': 'not_yet', 'remaining': 3})).outcome, RingOutcome.notYet);
    expect(ringResultOf(const ApiResult(200, {'result': 'callee_here', 'remaining': 3})).outcome, RingOutcome.calleeHere);
    expect(ringResultOf(const ApiResult(200, {'result': 'weird', 'remaining': 3})).outcome, RingOutcome.failed);
    expect(ringResultOf(const ApiResult(200, {'result': 'rung', 'remaining': -1})).outcome, RingOutcome.failed);
    expect(ringResultOf(const ApiResult(403, {'error': 'denied'})).outcome, RingOutcome.unavailable);
    expect(ringResultOf(const ApiResult(500, null)).outcome, RingOutcome.failed);
  });

  test('eventTypeOf — 서버 APP_EVENT_TYPES 8종과 같은 글자', () {
    expect(CallEvent.values.map(eventTypeOf).toList(),
        ['join_attempt', 'joined', 'join_failed', 'reconnecting', 'reconnected', 'left', 'backgrounded', 'foregrounded']);
  });

  test('uuidV4 모양', () {
    final u = uuidV4();
    expect(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$').hasMatch(u), isTrue);
  });

  test('AppConfig.originOf — https만(개발 PC localhost http는 허용)', () {
    expect(AppConfig.originOf('https://missionfriends.app/student/home').toString(), 'https://missionfriends.app');
    expect(AppConfig.originOf('http://localhost:3300/').toString(), 'http://localhost:3300');
    expect(AppConfig.originOf('http://missionfriends.app'), isNull);
    expect(AppConfig.originOf(''), isNull);
    expect(AppConfig.originOf('nope'), isNull);
  });

  test('WebView 안에서 열 주소 — 같은 출처만, 바깥 https는 휴대폰 브라우저로', () {
    final o = Uri.parse('https://missionfriends.app');
    expect(allowInWebView('https://missionfriends.app/student/home', o), isTrue);
    expect(allowInWebView('about:blank', o), isTrue);
    expect(allowInWebView('https://evil.missionfriends.app.example/', o), isFalse);
    expect(allowInWebView('http://missionfriends.app/', o), isFalse);
    expect(allowInWebView('https://missionfriends.app:8443/', o), isFalse);
    expect(openExternally('https://line.me/R/ti/p/x'), isTrue);
    expect(openExternally('intent://scan#Intent;end'), isFalse);
    expect(openExternally('javascript:alert(1)'), isFalse);
  });
}
