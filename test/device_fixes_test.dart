// 2026-12-26 기기 시험(안드로이드·아이패드) 뒤 고친 것의 단위 시험 — 조사(3-5)·부르기 상태(3-4)·통화 분(2-3)·알림 칸 약속(3-2).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:missionfriends/app/strings.dart';
import 'package:missionfriends/net/api.dart';
import 'package:missionfriends/net/call_api.dart';
import 'package:missionfriends/web/bridge.dart';

void main() {
  group('조사 — 앞 글자에 맞춰 하나로(3-5)', () {
    test('숫자로 끝나는 이름은 읽는 소리로', () {
      expect(T.waitingAlone.fill({'이름': '시험학생2'}).ko, '시험학생2를 기다리고 있어요');
      expect(T.waitingAlone.fill({'이름': '시험학생1'}).ko, '시험학생1을 기다리고 있어요');
      expect(T.partnerHere.fill({'이름': '시험학생4'}).ko, '시험학생4가 들어왔어요');
      expect(T.partnerHere.fill({'이름': '시험학생3'}).ko, '시험학생3이 들어왔어요');
      expect(T.partnerHere.fill({'이름': '학생10'}).ko, '학생10이 들어왔어요');
    });
    test('한글 받침·태국어·영어', () {
      expect(T.partnerHere.fill({'이름': '민트'}).ko, '민트가 들어왔어요');
      expect(T.partnerHere.fill({'이름': '선생님'}).ko, '선생님이 들어왔어요');
      expect(T.partnerHere.fill({'이름': 'Mint'}).ko, 'Mint가 들어왔어요');
      expect(T.partnerLeft.fill({'이름': '민지', '시각': '15:30'}).ko, contains('민지가 나갔어요. 기다리면 다시 부를 수 있어요.'));
    });
    test('시각 뒤도 같은 규칙(15:00 → 영, 15:05 → 오)', () {
      expect(T.ringBefore.fill({'시각': '15:00'}).ko, '15:00이 되면 부를 수 있어요');
      expect(T.ringBefore.fill({'시각': '15:05'}).ko, '15:05가 되면 부를 수 있어요');
    });
    test('"(를)" 같은 괄호 표기가 남지 않는다', () {
      for (final x in [T.waitingAlone, T.partnerHere, T.partnerWaiting, T.partnerLeft]) {
        expect(x.fill({'이름': '시험학생2', '시각': '15:00'}).ko, isNot(matches(RegExp(r'\(|\{'))));
      }
    });
  });

  group('부르기 상태 읽기(3-4)', () {
    test('다음 시각과 남은 횟수', () {
      final s = ringStatusOf(const ApiResult(200, {'nextAt': '2026-12-26T06:02:00.000Z', 'remaining': 2}))!;
      expect(s.nextAt, DateTime.utc(2026, 12, 26, 6, 2));
      expect(s.remaining, 2);
    });
    test('다 썼으면 nextAt null', () {
      final s = ringStatusOf(const ApiResult(200, {'nextAt': null, 'remaining': 0}))!;
      expect(s.nextAt, isNull);
      expect(s.remaining, 0);
    });
    test('모양이 틀리거나 실패면 null(버튼은 누를 수 있게 둔다)', () {
      expect(ringStatusOf(const ApiResult(200, {'nextAt': 'x', 'remaining': 1})), isNull);
      expect(ringStatusOf(const ApiResult(200, {'remaining': -1})), isNull);
      expect(ringStatusOf(const ApiResult(403, {'error': 'denied'})), isNull);
      expect(ringStatusOf(const ApiResult(0, null)), isNull);
    });
  });

  group('수업 전체 통화 분(2-3)', () {
    test('서버 분 / 실패면 null', () {
      expect(talkMinutesOf(const ApiResult(200, {'seconds': 993, 'minutes': 16})), 16);
      expect(talkMinutesOf(const ApiResult(200, {'minutes': -1})), isNull);
      expect(talkMinutesOf(const ApiResult(500, {'error': 'server_error'})), isNull);
    });
  });

  group('알림 칸 약속(3-2)', () {
    String m(Map<String, Object?> j) => jsonEncode({'v': bridgeVersion, ...j});
    test('웹 → 앱: 상태 묻기·설정 열기', () {
      expect(parseWebMessage(m({'type': 'askPushState'})), isA<AskPushStateMessage>());
      expect(parseWebMessage(m({'type': 'openNotificationSettings'})), isA<OpenNotificationSettingsMessage>());
    });
    test('앱 → 웹: pushState', () {
      expect(pushStateEvent(granted: true), {'type': 'pushState', 'granted': true});
    });
  });
}
