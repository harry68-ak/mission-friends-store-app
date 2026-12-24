import 'package:flutter_test/flutter_test.dart';
import 'package:missionfriends/push/payload.dart';

const session = '0b8e7d2c-1f3a-4c5d-9e6f-7a8b9c0d1e2f';
const ringId = '1c9f8e3d-2a4b-4d6e-8f70-8b9cad0e1f3a';
final sent = DateTime.utc(2026, 12, 24, 12, 0, 0);

Map<String, Object?> ringData([Map<String, Object?> over = const {}]) => {
      'v': '1',
      'type': 'ring',
      'classSessionId': session,
      'ringId': ringId,
      'callerName': '하늘 선생님',
      'startsAt': '2026-12-24T12:00:00Z',
      'closesAt': '2026-12-24T14:00:00Z',
      'sentAt': sent.toIso8601String(),
      ...over,
    };

void main() {
  group('parseRing', () {
    test('정상 — FCM 값은 글자로 옴', () {
      final r = parseRing(ringData())!;
      expect(r.classSessionId, session);
      expect(r.ringId, ringId);
      expect(r.callerName, '하늘 선생님');
      expect(r.closesAt, DateTime.utc(2026, 12, 24, 14));
    });

    test('입장권이 실려 와도 읽지 않는다(모델에 자리 없음)', () {
      final r = parseRing(ringData({'token': 'x', 'lkToken': 'y'}))!;
      expect(r.toExtra(receivedAt: sent).keys, isNot(contains('token')));
      expect(r.toExtra(receivedAt: sent).keys, isNot(contains('lkToken')));
    });

    test('모양이 틀리면 null', () {
      expect(parseRing(ringData({'type': 'open'})), isNull);
      expect(parseRing(ringData({'v': '2'})), isNull);
      expect(parseRing(ringData({'ringId': 'nope'})), isNull);
      expect(parseRing(ringData({'callerName': ''})), isNull);
      expect(parseRing(ringData({'closesAt': '2026-12-24T11:00:00Z'})), isNull);
      expect(parseRing(ringData({'sentAt': 'yesterday'})), isNull);
    });

    test('extra로 다시 읽기(켜질 때 정리·[받기])', () {
      final r = parseRing(ringData())!;
      final back = RingPayload.fromExtra(ringId, r.toExtra(receivedAt: sent))!;
      expect(back.classSessionId, session);
      expect(back.sentAt, sent);
      expect(RingPayload.fromExtra(ringId, null), isNull);
    });
  });

  group('ringIsFresh — 늦게 온 울림·닫힌 방은 띄우지 않음', () {
    final r = parseRing(ringData())!;
    test('경계', () {
      expect(ringIsFresh(r, sent), isTrue);
      expect(ringIsFresh(r, sent.add(ringMaxAge)), isTrue);
      expect(ringIsFresh(r, sent.add(ringMaxAge + const Duration(seconds: 1))), isFalse);
      // 기기 시계가 느림(보낸 시각이 미래) — 30초까지
      expect(ringIsFresh(r, sent.subtract(const Duration(seconds: 30))), isTrue);
      expect(ringIsFresh(r, sent.subtract(const Duration(seconds: 31))), isFalse);
    });
    test('방이 닫힐 시각이 지났으면 띄우지 않음', () {
      final late = parseRing(ringData({'closesAt': '2026-12-24T12:00:30Z'}))!;
      expect(ringIsFresh(late, sent.add(const Duration(seconds: 29))), isTrue);
      expect(ringIsFresh(late, sent.add(const Duration(seconds: 30))), isFalse);
    });
  });

  test('openPathOf', () {
    expect(openPathOf({'v': '1', 'type': 'open', 'path': '/student/home'}), '/student/home');
    expect(openPathOf({'v': '1', 'type': 'open', 'path': 'https://x.example'}), isNull);
    expect(openPathOf({'v': '1', 'type': 'ring', 'path': '/a'}), isNull);
    expect(openPathOf(const {}), isNull);
  });

  group('planCleanup — 켜질 때 정리(스파이크 8-4)', () {
    final now = sent.add(const Duration(seconds: 100));
    final ring = parseRing(ringData())!;
    ActiveCall call(String id, {bool accepted = false, Duration? age, bool hasRing = true}) => ActiveCall(
          id: id,
          accepted: accepted,
          receivedAt: age == null ? null : now.subtract(age),
          ring: hasRing ? ring : null,
        );

    test('방금 온 울림은 그대로, 오래된 울림·시각 모름은 끝냄', () {
      final p = planCleanup([
        call('fresh', age: const Duration(seconds: 10)),
        call('edge', age: ringCleanupAge),
        call('old', age: ringCleanupAge + const Duration(seconds: 1)),
        call('unknown'),
      ], now);
      expect(p.keep.map((c) => c.id), ['fresh', 'edge']);
      expect(p.end.map((c) => c.id), ['old', 'unknown']);
      expect(p.join, isNull);
    });

    test('받은 통화는 하나만 들어가고, 들어갈 수 없는 받은 통화는 끝냄', () {
      final p = planCleanup([
        call('a', accepted: true, age: const Duration(seconds: 5)),
        call('b', accepted: true, age: const Duration(seconds: 5)),
        call('c', accepted: true, age: const Duration(seconds: 5), hasRing: false),
      ], now);
      expect(p.join?.id, 'a');
      expect(p.end.map((c) => c.id), ['b', 'c']);
    });

    test('방이 닫힌 수업의 받은 통화는 들어가지 않고 끝냄', () {
      final p = planCleanup([call('a', accepted: true, age: const Duration(seconds: 5))], DateTime.utc(2026, 12, 24, 14));
      expect(p.join, isNull);
      expect(p.end.map((c) => c.id), ['a']);
    });

    test('지금 통화 중인 id는 건드리지 않음(대소문자 무시)', () {
      final p = planCleanup([call('ABC', accepted: true)], now, inCallId: 'abc');
      expect(p.keep.map((c) => c.id), ['ABC']);
      expect(p.end, isEmpty);
      expect(p.join, isNull);
    });
  });
}
