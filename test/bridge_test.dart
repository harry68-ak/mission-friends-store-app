import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:missionfriends/app/strings.dart';
import 'package:missionfriends/web/bridge.dart';

const id = '0b8e7d2c-1f3a-4c5d-9e6f-7a8b9c0d1e2f';

String msg(Map<String, Object?> m) => jsonEncode({'v': 1, ...m});

void main() {
  group('parseWebMessage', () {
    test('session — 역할·로그인 아님', () {
      expect((parseWebMessage(msg({'type': 'session', 'role': 'student'})) as SessionMessage).role, Role.student);
      expect((parseWebMessage(msg({'type': 'session', 'role': 'volunteer'})) as SessionMessage).role, Role.volunteer);
      expect((parseWebMessage(msg({'type': 'session', 'role': null})) as SessionMessage).role, isNull);
      // 운영자·마스터·모르는 역할은 앱 역할이 아니다 — 무시
      expect(parseWebMessage(msg({'type': 'session', 'role': 'admin'})), isNull);
      expect(parseWebMessage(msg({'type': 'session'})), isNull);
    });

    test('openCall — 모양이 맞을 때만', () {
      final ok = parseWebMessage(msg({
        'type': 'openCall',
        'classSessionId': id.toUpperCase(),
        'partnerName': '  민트  ',
        'startsAt': '2026-12-24T12:00:00Z',
        'closesAt': '2026-12-24T14:00:00Z',
      })) as OpenCallMessage;
      expect(ok.classSessionId, id);
      expect(ok.partnerName, '민트');
      expect(ok.closesAt, DateTime.utc(2026, 12, 24, 14));
      // 끝나는 시각이 시작보다 앞·같음, uuid 아님, 이름 없음 → 무시
      expect(parseWebMessage(msg({'type': 'openCall', 'classSessionId': id, 'partnerName': 'a', 'startsAt': '2026-12-24T12:00:00Z', 'closesAt': '2026-12-24T12:00:00Z'})), isNull);
      expect(parseWebMessage(msg({'type': 'openCall', 'classSessionId': 'x', 'partnerName': 'a', 'startsAt': '2026-12-24T12:00:00Z', 'closesAt': '2026-12-24T14:00:00Z'})), isNull);
      expect(parseWebMessage(msg({'type': 'openCall', 'classSessionId': id, 'partnerName': ' \n ', 'startsAt': '2026-12-24T12:00:00Z', 'closesAt': '2026-12-24T14:00:00Z'})), isNull);
    });

    test('판이 다르거나 JSON이 아니면 무시', () {
      expect(parseWebMessage(jsonEncode({'v': 2, 'type': 'closePanel'})), isNull);
      expect(parseWebMessage('not json'), isNull);
      expect(parseWebMessage('[1]'), isNull);
      expect(parseWebMessage(msg({'type': 'unknown'})), isNull);
    });

    test('closePanel · loggingOut · reported', () {
      expect(parseWebMessage(msg({'type': 'closePanel'})), isA<ClosePanelMessage>());
      expect(parseWebMessage(msg({'type': 'loggingOut'})), isA<LoggingOutMessage>());
      expect((parseWebMessage(msg({'type': 'reported', 'classSessionId': id})) as ReportedMessage).classSessionId, id);
      expect(parseWebMessage(msg({'type': 'reported'})), isNull);
    });
  });

  test('nameOf — 제어 문자 빼고 12글자까지(넘으면 11글자 + …)', () {
    expect(nameOf('하늘\n선생님'), '하늘선생님');
    expect(nameOf('가나다라마바사아자차카타파하'), '가나다라마바사아자차카…');
    expect(nameOf('가나다라마바사아자차카타'), '가나다라마바사아자차카타');
    expect(nameOf(3), isNull);
  });

  test('safePathOf — 우리 웹 안 상대 경로만', () {
    expect(safePathOf('/volunteer/home'), '/volunteer/home');
    expect(safePathOf('/student/home?x=1'), '/student/home?x=1');
    for (final bad in ['https://evil.example/', '//evil.example/x', 'volunteer/home', '/a\\b', '/a\nb', '', 'javascript:alert(1)']) {
      expect(safePathOf(bad), isNull, reason: bad);
    }
    expect(safePathOf('/${'a' * 300}'), isNull);
  });

  test('appEventScript — detail이 JS 값으로 안전하게 들어감', () {
    final s = appEventScript({'type': 'afterCall', 'x': "a'b\"</script>"});
    expect(s, startsWith("window.dispatchEvent(new CustomEvent('mf-app',{detail:"));
    final json = s.substring(s.indexOf('detail:') + 7, s.length - 4);
    expect(jsonDecode(json), {'v': 1, 'type': 'afterCall', 'x': "a'b\"</script>"});
  });

  test('패널·신고 경로', () {
    expect(panelPath(id, message: false), '/app/call-panel?session=$id&tab=material');
    expect(panelPath(id, message: true), '/app/call-panel?session=$id&tab=message');
    expect(reportPath(id), '/app/call-report?session=$id');
  });

  test('앱 → 웹 사건 — afterCall·tokensRemoved 모양(웹 parseAppEvent와 같은 키, v는 appEventScript가 붙임)', () {
    expect(appEventScript(tokensRemovedEvent()), contains('{"v":1,"type":"tokensRemoved"}'));
    expect(appEventScript(afterCallEvent(id, AfterCallAction.record)),
        contains('{"v":1,"type":"afterCall","classSessionId":"$id","action":"record"}'));
  });
}
