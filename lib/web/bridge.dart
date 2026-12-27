// 웹 ↔ 앱 경계 약속(docs/WEB_APP_BRIDGE.md). 웹 화면은 window.MFApp.postMessage(JSON 글자)로 앱에 말하고,
// 앱은 window에 'mf-app' 사건(CustomEvent, detail = JSON 값)을 보내 웹에 말한다.
// 웹에서 온 값은 믿지 않는다 — 여기서 모양을 거르고, 틀리면 무시한다(앱이 멈추지 않게). 입장권·비밀 값은 오가지 않는다.
import 'dart:convert';

import '../app/strings.dart';

const bridgeVersion = 1;

sealed class WebMessage {
  const WebMessage();
}

/// 웹이 페이지를 열 때마다 보낸다. role이 null이면 로그인 아님(로그아웃 뒤 포함) — 앱은 푸시 등록을 지운다.
class SessionMessage extends WebMessage {
  const SessionMessage(this.role);
  final Role? role;
}

/// [수업 입장]·[다시 들어가기](S01) → 앱이 S02를 연다. 입장권은 앱이 서버에서 받는다(웹이 넘기지 않음).
class OpenCallMessage extends WebMessage {
  const OpenCallMessage({required this.classSessionId, required this.partnerName, required this.closesAt, required this.startsAt});
  final String classSessionId;
  final String partnerName;
  final DateTime closesAt;
  final DateTime startsAt;
}

/// 웹이 로그아웃을 하기 직전 — 앱은 아직 로그인 쿠키가 있을 때 이 기기 푸시 토큰을 지운다(로그아웃 뒤 남의 알림이 오지 않게).
class LoggingOutMessage extends WebMessage {
  const LoggingOutMessage();
}

/// 통화 중 칸(S06)이나 신고(S09) 웹 화면이 "칸 닫기"를 요청.
class ClosePanelMessage extends WebMessage {
  const ClosePanelMessage();
}

/// 통화 중 신고(S09)가 접수됨 → 앱은 통화를 끝내고 S08 대신 신고 접수 화면(웹)을 그대로 둔다.
class ReportedMessage extends WebMessage {
  const ReportedMessage(this.classSessionId);
  final String classSessionId;
}

/// 앱 메뉴 알림 칸이 휴대폰 알림 허용 상태를 묻는다(2026-12-26 3-2) — 앱은 pushStateEvent로 답한다.
class AskPushStateMessage extends WebMessage {
  const AskPushStateMessage();
}

/// 앱 메뉴 알림 칸을 누름 — 휴대폰의 이 앱 알림 설정을 연다(켜고 끄기는 휴대폰 설정에서).
class OpenNotificationSettingsMessage extends WebMessage {
  const OpenNotificationSettingsMessage();
}

/// 대화방 파일을 누름(2026-12-27 C) — 앱이 /api/messages/file?messageId=를 같은 로그인 쿠키로 받아 휴대폰의 기본 앱으로 연다.
/// 웹은 주소·경로를 넘기지 않는다(번호·이름·형식만). 이름은 저장할 때 쓰는 이름이라 여기서 다시 거른다.
class OpenFileMessage extends WebMessage {
  const OpenFileMessage({required this.messageId, required this.fileName, required this.fileType});
  final String messageId;
  final String fileName;
  final String fileType;
}

/// 받는 형식(웹 src/lib/constants.ts MESSAGE_FILE_TYPES와 같은 값 — 바꾸면 둘 다)
const fileMimes = {
  'pdf': 'application/pdf',
  'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
};

/// 메신저 파일 상한(웹 MESSAGE_FILE_LIMITS.maxBytes와 같은 값)
const messageFileMaxBytes = 10 * 1024 * 1024;

/// 저장할 이름 — 경로·예약 글자·제어 문자를 빼고 120자 안에서, 끝은 판정된 형식으로. 비면 "file.형식".
String safeFileNameOf(Object? v, String type) {
  final raw = v is String ? v : '';
  var base = raw.replaceAll(RegExp(r'[\u0000-\u001f\u007f/\\:*?"<>|]'), '').trim();
  base = base.replaceFirst(RegExp(r'\.[A-Za-z0-9]+$'), '').trim().replaceFirst(RegExp(r'^\.+'), '');
  if (base.isEmpty) base = 'file';
  final room = 120 - type.length - 1;
  final runes = base.runes.toList();
  if (runes.length > room) base = String.fromCharCodes(runes.take(room));
  return '$base.$type';
}

final _uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');

String? uuidOf(Object? v) {
  if (v is! String) return null;
  final s = v.trim().toLowerCase();
  return _uuid.hasMatch(s) ? s : null;
}

/// 화면에 쓰는 상대 이름 — 휴대폰 전화 화면에서 흐르지 않게 짧게(스파이크 8-2 26번). 줄바꿈·제어 문자는 뺀다.
const partnerNameMax = 12;

String? nameOf(Object? v) {
  if (v is! String) return null;
  final s = v.replaceAll(RegExp(r'[\u0000-\u001f\u007f]'), '').trim();
  if (s.isEmpty) return null;
  final chars = s.runes.toList();
  return chars.length <= partnerNameMax ? s : '${String.fromCharCodes(chars.take(partnerNameMax - 1))}…';
}

DateTime? timeOf(Object? v) => v is String ? DateTime.tryParse(v)?.toUtc() : null;

/// JSON 글자 하나를 읽는다. 판이 다르거나 모양이 틀리면 null.
WebMessage? parseWebMessage(String raw) {
  Object? j;
  try {
    j = jsonDecode(raw);
  } on FormatException {
    return null;
  }
  if (j is! Map || j['v'] != bridgeVersion) return null;
  switch (j['type']) {
    case 'session':
      if (!j.containsKey('role')) return null;
      if (j['role'] == null) return const SessionMessage(null);
      final r = roleOf(j['role']);
      return r == null ? null : SessionMessage(r);
    case 'openCall':
      final id = uuidOf(j['classSessionId']);
      final name = nameOf(j['partnerName']);
      final closes = timeOf(j['closesAt']);
      final starts = timeOf(j['startsAt']);
      if (id == null || name == null || closes == null || starts == null || !closes.isAfter(starts)) return null;
      return OpenCallMessage(classSessionId: id, partnerName: name, closesAt: closes, startsAt: starts);
    case 'loggingOut':
      return const LoggingOutMessage();
    case 'closePanel':
      return const ClosePanelMessage();
    case 'reported':
      final id = uuidOf(j['classSessionId']);
      return id == null ? null : ReportedMessage(id);
    case 'askPushState':
      return const AskPushStateMessage();
    case 'openNotificationSettings':
      return const OpenNotificationSettingsMessage();
    case 'openFile':
      final id = uuidOf(j['messageId']);
      final type = j['fileType'];
      if (id == null || type is! String || !fileMimes.containsKey(type)) return null;
      return OpenFileMessage(messageId: id, fileName: safeFileNameOf(j['fileName'], type), fileType: type);
  }
  return null;
}

/// 통화 뒤(S08)에 사용자가 고른 것 — 경로는 웹이 정한다(같은 값을 두 곳에 두지 않음, CLAUDE.md 6항).
enum AfterCallAction { record, home, help, reschedule, cantMake, word, report }

/// 앱 → 웹 사건. 웹은 window.addEventListener('mf-app', e => e.detail)로 받는다.
String appEventScript(Map<String, Object?> detail) {
  final payload = jsonEncode({'v': bridgeVersion, ...detail});
  // jsonEncode 결과는 그대로 JS 값으로 쓸 수 있다(문자열은 따옴표·역슬래시가 이스케이프됨). </script> 걱정이 없는 evaluate 경로.
  return "window.dispatchEvent(new CustomEvent('mf-app',{detail:$payload}));";
}

/// 로그아웃 전 토큰 지우기를 마침(웹이 기다림 — 웹 src/lib/app/appBridge.ts notifyAppBeforeLogout)
Map<String, Object?> tokensRemovedEvent() => {'type': 'tokensRemoved'};

/// 휴대폰 알림 허용 상태(웹 src/lib/app/appBridge.ts AppEvent pushState)
/// 파일 열기가 안 됨(받기 실패·열 앱 없음 — 웹 AppEvent fileOpenFailed)
Map<String, Object?> fileOpenFailedEvent(String messageId) => {'type': 'fileOpenFailed', 'messageId': messageId};

Map<String, Object?> pushStateEvent({required bool granted}) => {'type': 'pushState', 'granted': granted};

/// 이 웹 화면이 사람에게 보이는가(2026-12-27 새 메시지마다 알림 — 웹 src/lib/app/pageShown.ts). 앱이 앞(resumed)이고 통화 화면이 덮지 않을 때만 true.
/// 웹은 이것이 false인 동안 대화방을 "보고 있음"으로 치지 않는다(읽음·보고 있음 표시를 하지 않음 → 메시지 알림이 그대로 온다).
Map<String, Object?> visibilityEvent({required bool visible}) => {'type': 'visibility', 'visible': visible};

Map<String, Object?> afterCallEvent(String classSessionId, AfterCallAction action) =>
    {'type': 'afterCall', 'classSessionId': classSessionId, 'action': action.name};

/// 푸시·웹에서 온 "열 곳"은 우리 웹 안의 상대 경로만 받는다("/"로 시작, "//"·역슬래시·제어 문자 없음).
String? safePathOf(Object? v) {
  if (v is! String || v.isEmpty || v.length > 300) return null;
  if (!v.startsWith('/') || v.startsWith('//') || v.contains('\\')) return null;
  if (RegExp(r'[\u0000-\u001f\u007f]').hasMatch(v)) return null;
  final u = Uri.tryParse(v);
  if (u == null || u.hasScheme || u.hasAuthority) return null;
  return v;
}

/// 통화 중 칸(S06)·통화 중 신고(S09)의 웹 경로 — 웹 저장소가 이 경로로 화면을 만든다(docs/WEB_APP_BRIDGE.md 3장).
String panelPath(String classSessionId, {required bool message}) =>
    '/app/call-panel?session=$classSessionId&tab=${message ? 'message' : 'material'}';

String reportPath(String classSessionId) => '/app/call-report?session=$classSessionId';
