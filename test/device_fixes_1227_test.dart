// 2026-12-27 기기 시험 뒤 고친 것의 단위 시험 — 홈에서 뒤로 버튼(A1)·불러오기 실패 안내(C10)·부르기 이유 문구(A2).
import 'package:flutter_test/flutter_test.dart';
import 'package:missionfriends/app/strings.dart';
import 'package:missionfriends/web/web_view.dart';

void main() {
  group('홈 화면인가(A1 — 뒤로 버튼 두 번이면 앱을 닫는 화면)', () {
    test('첫 화면·학생/선생님 홈·매칭 대기', () {
      for (final u in [
        'https://example.app/',
        'https://example.app',
        'https://example.app/student/home',
        'https://example.app/volunteer/home/',
        'https://example.app/student/wait?x=1',
        'https://example.app/volunteer/wait',
      ]) {
        expect(isHomePath(u), isTrue, reason: u);
      }
    });
    test('그 밖의 화면은 아님(웹 안에서 뒤로 — 예전 그대로)', () {
      for (final u in ['https://example.app/student/messages', 'https://example.app/volunteer/home/x', 'https://example.app/student/menu', null, '']) {
        expect(isHomePath(u), isFalse, reason: '$u');
      }
    });
  });

  test('불러오기 실패 중 무시하는 것은 아이폰의 취소(-999)·막힘(102)뿐(C10)', () {
    expect(ignorableLoadError(-999, ios: true), isTrue);
    expect(ignorableLoadError(102, ios: true), isTrue);
    expect(ignorableLoadError(-1009, ios: true), isFalse); // 인터넷 끊김은 안내를 보인다
    expect(ignorableLoadError(-999, ios: false), isFalse);
  });

  test('문구 — 학생은 태국어 함께, 선생님은 한국어만', () {
    expect(T.ringWaitReason.forRole(Role.volunteer), '알림을 보냈어요. 조금만 기다려 주세요');
    expect(T.ringWaitReason.forRole(Role.student), contains('\n'));
    expect(T.exitAgain.ko, '한 번 더 누르면 종료돼요');
    expect(T.good.forRole(Role.student), '좋음\nดี');
  });
}
