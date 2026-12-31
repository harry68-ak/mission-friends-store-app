import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:missionfriends/push/push_service.dart';

// 서버에 보내는 앱 판(PushService.appVersion)이 pubspec.yaml의 version(+ 앞)과 같은지 — 판을 올리고 상수를 잊으면 여기서 실패한다(2026-12-31).
void main() {
  test('PushService.appVersion = pubspec.yaml version 앞부분', () {
    final line = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    final name = line.substring('version:'.length).trim().split('+').first;
    expect(PushService.appVersion, name);
  });
}
