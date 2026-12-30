// 혼자 기다림 카드의 [부르기] 대기 안내(🔄2026-12-30 개발마스터): "알림을 보냈어요"는 이 통화에서 내가 [부르기]로 실제로 보낸 뒤에만,
// 그 밖에는 "○분 ○초 뒤에 부를 수 있어요"만. 2분 간격 규칙과 서버는 그대로다.
import 'package:flutter_test/flutter_test.dart';
import 'package:missionfriends/app/strings.dart';
import 'package:missionfriends/call/call_rules.dart';
import 'package:missionfriends/net/call_api.dart';

void main() {
  group('ringWaitLines', () {
    test('내가 아직 부르지 않음(예: 수업 처음 자동 기다림 알림으로 생긴 2분) — 남은 시간만', () {
      final lines = ringWaitLines(rangThisCall: false, left: '1분 20초');
      expect(lines.map((x) => x.forRole(Role.volunteer)).toList(), ['1분 20초 뒤에 부를 수 있어요']);
      expect(lines.map((x) => x.ko).join(), isNot(contains('알림을 보냈어요')));
    });

    test('이 통화에서 내가 [부르기]로 보낸 뒤 — "알림을 보냈어요" + 남은 시간', () {
      final lines = ringWaitLines(rangThisCall: true, left: '1분 20초');
      expect(lines.map((x) => x.forRole(Role.volunteer)).toList(), ['알림을 보냈어요. 조금만 기다려 주세요', '1분 20초 뒤에 부를 수 있어요']);
      // 학생은 한·태 병기 그대로
      expect(lines.first.forRole(Role.student), contains('\n'));
    });
  });

  group('rangByMeAfter — 실제로 보냈을 때(rung)만 참, 한 번 참이면 그 통화 동안 유지', () {
    test('처음 상태에서', () {
      expect(rangByMeAfter(false, RingOutcome.rung), isTrue);
      for (final o in RingOutcome.values.where((o) => o != RingOutcome.rung)) {
        expect(rangByMeAfter(false, o), isFalse, reason: '$o');
      }
    });
    test('이미 보낸 뒤에는 다음 결과가 거절이어도 유지', () {
      for (final o in RingOutcome.values) {
        expect(rangByMeAfter(true, o), isTrue, reason: '$o');
      }
    });
  });
}
