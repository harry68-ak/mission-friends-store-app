// 상대가 나간 뒤 [기다리기] → 혼자 기다리는 화면([부르기] 포함)으로(2026-12-29 기기 시험 — 전에는 카드가 그대로였고 다시 부를 수 없었다).
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:missionfriends/app/strings.dart';
import 'package:missionfriends/call/call_audio.dart';
import 'package:missionfriends/call/call_controller.dart';
import 'package:missionfriends/call/call_rules.dart';
import 'package:missionfriends/net/api.dart';
import 'package:missionfriends/net/call_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('alonePhase — 처음 혼자면 기다림, 함께 있다 나가면 카드, [기다리기] 뒤에는 다시 기다림', () {
    expect(alonePhase(everTogether: false, keptWaiting: false), CallPhase.waiting);
    expect(alonePhase(everTogether: true, keptWaiting: false), CallPhase.partnerLeft);
    expect(alonePhase(everTogether: true, keptWaiting: true), CallPhase.waiting);
  });

  test('waitingCardOf — 나갔어요 카드 / 혼자 기다림([부르기]) / 통화 중엔 없음', () {
    expect(waitingCardOf(CallPhase.partnerLeft), WaitingCard.partnerLeft);
    expect(waitingCardOf(CallPhase.waiting), WaitingCard.alone);
    expect(waitingCardOf(CallPhase.inCall), WaitingCard.none);
    expect(waitingCardOf(CallPhase.reconnecting), WaitingCard.none);
  });

  test('CallController.keepWaiting — 나갔어요 카드에서 누르면 혼자 기다림으로 바뀌고 화면에 알린다', () {
    final c = CallController(
      CallContext(classSessionId: 's1', partnerName: '솜', role: Role.volunteer, startsAt: DateTime.utc(2026, 12, 29, 12), closesAt: DateTime.utc(2026, 12, 29, 13)),
      CallApi(Api()),
      audio: CallAudio(channel: const MethodChannel('test/none'), android: true),
    );
    c.everTogether = true;
    c.phase = CallPhase.partnerLeft;
    var notified = 0;
    c.addListener(() => notified++);
    c.keepWaiting();
    expect(c.phase, CallPhase.waiting);
    expect(waitingCardOf(c.phase), WaitingCard.alone); // [부르기]가 있는 카드
    expect(notified, 1);
    // 이미 통화 중이면 바꾸지 않는다(늦게 누른 경우)
    c.phase = CallPhase.inCall;
    c.keepWaiting();
    expect(c.phase, CallPhase.inCall);
  });
}
