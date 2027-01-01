// 🔄2027-01-01 운영 통화 09:11 — 화면을 끈 채 부르기를 받아 들어가는 중에 앱이 앞으로 오자 "다시 들어가기"(auto_rejoin)가 겹쳐
// 같은 사람이 두 번 입장(duplicateIdentity)해 끊기고 연결 시간 초과(TimeoutException)가 났다. 입장은 한 번에 하나만 돈다.
// LiveKit 방에는 붙지 않는다 — 입장권 단계에서 멈춰 두고 본다(입장권을 주면 방을 만들기 전에 버려지는지까지).
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:missionfriends/app/strings.dart';
import 'package:missionfriends/call/call_audio.dart';
import 'package:missionfriends/call/call_controller.dart';
import 'package:missionfriends/call/call_rules.dart';
import 'package:missionfriends/net/api.dart';
import 'package:missionfriends/net/call_api.dart';

class _FakeCallApi extends CallApi {
  _FakeCallApi() : super(Api());
  final tokens = <Completer<TokenResult>>[];
  final events = <CallEvent>[];

  @override
  Future<TokenResult> token(String classSessionId) {
    final c = Completer<TokenResult>();
    tokens.add(c);
    return c.future;
  }

  @override
  Future<void> event(String classSessionId, CallEvent e, [Map<String, Object> detail = const {}]) async => events.add(e);
}

CallController _controller(_FakeCallApi api) => CallController(
      CallContext(classSessionId: 's1', partnerName: '솜', role: Role.volunteer, startsAt: DateTime.utc(2027, 1, 1, 2), closesAt: DateTime.utc(2099, 1, 1)),
      api,
      audio: CallAudio(channel: const MethodChannel('test/none'), android: true),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('입장을 두 번 불러도 입장권은 한 번만 받는다(두 번째는 도는 입장을 기다림)', () async {
    final api = _FakeCallApi();
    final c = _controller(api);
    final a = c.join(camera: false);
    final b = c.join(camera: false);
    await Future<void>.delayed(Duration.zero);
    expect(api.tokens.length, 1);
    expect(c.joining, isTrue);
    expect(c.phase, CallPhase.joining);
    api.tokens.single.complete(const TokenDenied('closed'));
    await Future.wait([a, b]);
    expect(c.joining, isFalse);
    expect(c.phase, CallPhase.failed);
  });

  test('입장권을 기다리는 사이 [나가기] — 늦게 온 입장권으로 방을 만들지 않는다', () async {
    final api = _FakeCallApi();
    final c = _controller(api);
    final a = c.join(camera: false);
    await Future<void>.delayed(Duration.zero);
    await c.leave();
    expect(c.phase, CallPhase.ended);
    // 방을 만들었다면 이 주소로 연결을 시도해 실패·시간 초과 기록(joinFailed)이 남는다
    api.tokens.single.complete(const TokenOk(serverUrl: 'wss://invalid.invalid', token: 'x', roomName: 'r'));
    await a;
    expect(c.room, isNull);
    expect(c.phase, CallPhase.ended);
    expect(api.events, isNot(contains(CallEvent.joinFailed)));
    expect(api.events, isNot(contains(CallEvent.joined)));
  });

  test('나간 뒤 [다시 시도] — 새 입장이 시작되고, 늦게 끝난 옛 입장은 새 입장의 화면을 바꾸지 않는다', () async {
    final api = _FakeCallApi();
    final c = _controller(api);
    final old = c.join(camera: false);
    await Future<void>.delayed(Duration.zero);
    await c.leave();
    final again = c.retry(camera: false);
    await pumpEventQueue(); // [다시 시도]는 앞 입장을 닫은 뒤(소리 끄기 등) 입장권을 받는다
    expect(api.tokens.length, 2); // 옛 입장에 묶이지 않고 새로 받는다
    api.tokens[0].complete(const TokenDenied('closed')); // 옛 입장 — 버려져야 한다
    await old;
    expect(c.phase, CallPhase.joining);
    expect(c.problem, isNull);
    api.tokens[1].complete(const TokenDenied('closed'));
    await again;
    expect(c.phase, CallPhase.failed);
  });

  test('rejoinOnResume — 들어가는 중·다시 들어가는 중·끝내는 중이면 다시 들어가지 않는다', () {
    bool go({bool hasRoom = true, bool joining = false, bool rejoining = false, bool ending = false, bool connected = false, bool likelyDropped = false}) =>
        rejoinOnResume(hasRoom: hasRoom, joining: joining, rejoining: rejoining, ending: ending, connected: connected, likelyDropped: likelyDropped);
    expect(go(), isTrue); // 연결이 끊긴 채 앞으로 옴 — 전과 같이 다시 들어간다
    expect(go(joining: true), isFalse); // 09:11 — 부르기를 받아 들어가는 중
    expect(go(rejoining: true), isFalse);
    expect(go(ending: true), isFalse);
    expect(go(hasRoom: false), isFalse);
    expect(go(connected: true), isFalse);
    expect(go(connected: true, likelyDropped: true), isTrue); // 등록 없이 오래 뒤에 있었음 — 전과 같다
    expect(go(connected: true, likelyDropped: true, joining: true), isFalse);
  });

  test('disconnectActionOf — 같은 계정이 다른 곳에서 들어와 밀려나면 다시 들어가지 않는다', () {
    expect(disconnectActionOf('duplicateIdentity'), DisconnectAction.replaced);
    expect(disconnectActionOf('roomDeleted'), DisconnectAction.serverClosed);
    expect(disconnectActionOf('participantRemoved'), DisconnectAction.serverClosed);
    expect(disconnectActionOf('unknown'), DisconnectAction.rejoin);
    expect(disconnectActionOf(null), DisconnectAction.rejoin);
  });
}
