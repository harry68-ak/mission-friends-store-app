// 통화 소리 경로(2026-12-28 기기 시험 — 안드로이드에서 상대 소리가 수화기로 나옴): 기본 스피커·이어폰 우선 규칙의 앱 쪽 약속.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:missionfriends/call/call_audio.dart';
import 'package:missionfriends/incoming/ring_service.dart';
import 'package:missionfriends/push/payload.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const ch = MethodChannel('mf/audio_test');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (c) async {
      calls.add(c);
      return null;
    });
  });

  test('안드로이드: 휴대폰 통화 id로 경로를 맞추고, 끝나면 멈춤', () async {
    final a = CallAudio(channel: ch, android: true);
    await a.route('ring-1');
    await a.stop();
    expect(calls.map((c) => c.method), ['callAudioRoute', 'callAudioStop']);
    expect(calls.first.arguments, {'id': 'ring-1'});
  });

  test('안드로이드: 휴대폰 통화 등록이 없어도(id 없음) 부름 — 음량 버튼·기기 변화 듣기는 그대로', () async {
    await CallAudio(channel: ch, android: true).route(null);
    expect(calls.single.arguments, {'id': null});
  });

  test('아이폰·아이패드: 앱 쪽 부름 없음(LiveKit videoChat·스피커 기본이 맡음)', () async {
    final a = CallAudio(channel: ch, android: false);
    await a.route('x');
    await a.stop();
    expect(calls, isEmpty);
  });

  test('안드로이드 쪽이 실패해도 통화를 막지 않음', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, (c) async => throw PlatformException(code: 'x'));
    await CallAudio(channel: ch, android: true).route('a');
  });

  test('울림(아이폰): 소리 모드 videoChat — 받아 들어가도 스피커 기본', () {
    final p = ringParams(
      RingPayload(
        classSessionId: '11111111-1111-4111-8111-111111111111',
        ringId: '22222222-2222-4222-8222-222222222222',
        callerName: '선생님',
        startsAt: DateTime.utc(2026, 12, 28, 14),
        closesAt: DateTime.utc(2026, 12, 28, 15),
        sentAt: DateTime.utc(2026, 12, 28, 14),
      ),
      receivedAt: DateTime.utc(2026, 12, 28, 14),
    );
    expect(p.ios?.audioSessionMode, 'videoChat');
  });
}
