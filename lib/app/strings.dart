// 통화 화면 문구(화면정의서 통화·메신저 v1.0 S02~S08). 학생은 한·태 병기, 선생님은 한국어만(화면정의서 0장).
// 태국어는 모두 초안 — [번역검수필요](CLAUDE.md 2항). 개발이 끝나기 전 한 번에 검수 목록으로 묶는다(화면정의서 4장).
// 웹 화면 문구는 웹 저장소 다국어 파일이 맡고, 여기에는 Flutter가 그리는 화면 문구만 둔다.

enum Role { student, volunteer }

Role? roleOf(Object? v) => switch (v) {
      'student' => Role.student,
      'volunteer' => Role.volunteer,
      _ => null,
    };

class Txt {
  const Txt(this.ko, this.th);
  final String ko;

  /// [번역검수필요] 태국어 초안
  final String th;

  /// 학생은 "한국어\n태국어", 선생님은 한국어만.
  String forRole(Role role) => role == Role.student && th.isNotEmpty ? '$ko\n$th' : ko;

  /// {이름}·{시각} 같은 자리를 채운다.
  Txt fill(Map<String, String> v) {
    String f(String s) => v.entries.fold(s, (acc, e) => acc.replaceAll('{${e.key}}', e.value));
    return Txt(f(ko), f(th));
  }
}

class T {
  T._();

  // S02 미리보기
  static const enter = Txt('들어가기', 'เข้าห้อง');
  static const endsAt = Txt('통화는 {시각}에 끝나요', 'การโทรจะจบเวลา {시각}');
  static const cameraBlocked = Txt('카메라를 쓸 수 없어요\n소리로만 수업할 수 있어요', 'ใช้กล้องไม่ได้\nเรียนด้วยเสียงอย่างเดียวได้');
  static const howToAllowCamera = Txt('카메라 허용하는 법', 'วิธีอนุญาตกล้อง');
  static const enterAnyway = Txt('그대로 들어가기', 'เข้าห้องเลย');
  static const micBlocked = Txt('마이크를 쓸 수 없어 들어갈 수 없어요\n설정에서 마이크를 허용해 주세요', 'ใช้ไมค์ไม่ได้ จึงเข้าห้องไม่ได้\nกรุณาอนุญาตไมค์ในการตั้งค่า');
  static const openSettings = Txt('설정 열기', 'เปิดการตั้งค่า');
  static const partnerWaiting = Txt('{이름}이(가) 기다리고 있어요', '{이름} กำลังรออยู่');
  static const back = Txt('돌아가기', 'กลับ');

  // S04 혼자 기다림
  static const ringBefore = Txt('{시각}이 되면 부를 수 있어요', 'เรียกได้ตอนเวลา {시각}');
  static const ring = Txt('부르기 · {n}번 남음', 'เรียก · เหลือ {n} ครั้ง');
  static const ringSent = Txt('불렀어요', 'เรียกแล้ว');
  static const ringWait = Txt('조금 뒤에 다시 부를 수 있어요', 'รอสักครู่แล้วเรียกใหม่ได้');
  static const ringLimit = Txt('오늘은 어려운가 봐요\n{시각}까지는 들어올 수 있어요', 'วันนี้อาจไม่สะดวก\nเข้าห้องได้ถึงเวลา {시각}');
  static const ringUnavailable = Txt('지금은 부를 수 없어요', 'ตอนนี้เรียกไม่ได้');
  static const partnerHere = Txt('{이름}이(가) 들어왔어요', '{이름} เข้ามาแล้ว');
  static const missionView = Txt('오늘의 Mission 보기', 'ดู Mission วันนี้');
  static const waitingAlone = Txt('{이름}을(를) 기다리고 있어요', 'กำลังรอ {이름}');

  // S05 통화 중
  static const partnerCameraOff = Txt('카메라가 꺼져 있어요\n소리는 들려요', 'กล้องปิดอยู่\nยังได้ยินเสียง');
  static const weakConnection = Txt('카메라를 끄면 나아질 수 있어요', 'ปิดกล้องอาจช่วยให้ดีขึ้น');
  static const fiveMinLeft = Txt('5분 뒤에 끝나요', 'อีก 5 นาทีจะจบ');
  static const oneMinLeft = Txt('1분 뒤에 끝나요', 'อีก 1 นาทีจะจบ');
  static const mute = Txt('음소거', 'ปิดเสียง');
  static const unmute = Txt('음소거 풀기', 'เปิดเสียง');
  static const cameraOff = Txt('카메라 끄기', 'ปิดกล้อง');
  static const cameraOn = Txt('카메라 켜기', 'เปิดกล้อง');
  static const leave = Txt('나가기', 'ออก');
  static const report = Txt('신고', 'แจ้ง');

  // S06 칸
  static const tabMaterial = Txt('자료', 'เอกสาร');
  static const tabMessage = Txt('메시지', 'ข้อความ');

  // S07 연결 문제
  static const reconnecting = Txt('다시 연결하는 중…\n와이파이나 데이터를 확인해 주세요', 'กำลังเชื่อมต่อใหม่…\nกรุณาตรวจสอบ Wi-Fi หรืออินเทอร์เน็ต');
  static const cannotConnect = Txt('연결이 안 돼요', 'เชื่อมต่อไม่ได้');
  static const tryThese = Txt(
    '해 볼 것\n1. 와이파이 ↔ 데이터 바꾸기\n2. 앱 다시 열기\n3. 휴대폰 다시 켜기\n\n운영자는 바로 도와드리기 어려워요. 오늘 수업은 일정을 다시 잡아 주세요.',
    'ลองทำดังนี้\n1. สลับ Wi-Fi ↔ อินเทอร์เน็ตมือถือ\n2. เปิดแอปใหม่\n3. รีสตาร์ทโทรศัพท์\n\nผู้ดูแลช่วยทันทีไม่ได้ กรุณานัดเรียนใหม่',
  );
  static const retry = Txt('다시 시도', 'ลองใหม่');
  static const reschedule = Txt('일정 옮기기', 'เลื่อนนัด');
  static const cantMake = Txt('이번 수업은 못 해요', 'ครั้งนี้เรียนไม่ได้');
  static const askHelp = Txt('도움 요청', 'ขอความช่วยเหลือ');
  static const partnerLeft = Txt('{이름}이(가) 나갔어요\n통화를 마칠까요? {이름}은(는) {시각}까지 다시 들어올 수 있어요', '{이름} ออกไปแล้ว\nจบการโทรไหม? {이름} กลับเข้ามาได้ถึงเวลา {시각}');
  static const finishCall = Txt('통화 마치기', 'จบการโทร');
  static const keepWaiting = Txt('기다리기', 'รอต่อ');
  static const rejoin = Txt('다시 들어가기', 'เข้าห้องอีกครั้ง');

  // S08 통화 뒤
  static const callEnded = Txt('통화가 끝났어요 · 통화 {n}분', 'จบการโทรแล้ว · {n} นาที');
  static const neverConnected = Txt('통화가 이어지지 않았어요', 'การโทรไม่ได้เชื่อมต่อ');
  static const recordPrefilled = Txt("수업 기록에 '앱 통화 {n}분'이 미리 들어가 있어요. 완료는 직접 눌러 주세요.", '');
  static const writeRecord = Txt('수업 기록 쓰기', '');
  static const later = Txt('나중에', '');
  static const anythingWrong = Txt('불편한 일이 있었나요?', 'มีเรื่องไม่สบายใจไหม?');
  static const leaveWord = Txt('오늘 한마디 남기기', 'ฝากข้อความวันนี้');
  static const home = Txt('홈으로', 'กลับหน้าแรก');
  static const helpCantCall = Txt('도움 요청 — 통화가 안 돼요', 'ขอความช่วยเหลือ — โทรไม่ได้');
  static const blockedEnded = Txt(
    '통화가 끝났어요\n운영자 확인이 필요해 지금은 통화·메시지를 할 수 없어요. 확인이 끝나면 알려 드릴게요.',
    'จบการโทรแล้ว\nต้องรอผู้ดูแลตรวจสอบ ตอนนี้จึงโทรและส่งข้อความไม่ได้ จะแจ้งเมื่อตรวจสอบเสร็จ',
  );
  static const quality = Txt('통화 품질은 어땠나요?(선택)', 'คุณภาพการโทรเป็นอย่างไร? (ไม่บังคับ)');
  static const good = Txt('좋음', 'ดี');
  static const okay = Txt('보통', 'พอใช้');
  static const bad = Txt('나쁨', 'ไม่ดี');

  // S03 울림(휴대폰 전화 화면 — 짧게, 스파이크 8-2 26번)
  static const ringHandle = '수업에 불러요';
  static const appName = '미션프랜즈';

  // 공통
  static const noServer = Txt('연결할 주소가 없어요(시험 빌드 설정 확인)', '');
  static const loadFailed = Txt('화면을 불러오지 못했어요', 'โหลดหน้าจอไม่ได้');
  static const onHold = Txt('운영자 확인이 필요해 지금은 통화·메시지를 할 수 없어요', 'ต้องรอผู้ดูแลตรวจสอบ ตอนนี้จึงโทรและส่งข้อความไม่ได้');
  static const tooEarly = Txt('아직 들어갈 수 없어요', 'ยังเข้าห้องไม่ได้');
  static const tooLate = Txt('입장 시간이 지났어요', 'หมดเวลาเข้าห้องแล้ว');
  static const notAvailable = Txt('지금은 들어갈 수 없어요', 'ตอนนี้เข้าห้องไม่ได้');
  static const loginAgain = Txt('다시 로그인해 주세요', 'กรุณาเข้าสู่ระบบอีกครั้ง');
}
