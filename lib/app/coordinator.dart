// 앱 전체의 흐름 한 곳: 웹에서 온 말(bridge) · 울림 [받기] · 알림 누름 → 어느 화면을 열지.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../call/call_controller.dart';
import '../call/call_rules.dart';
import '../call/call_screen.dart';
import '../incoming/ring_service.dart';
import '../net/api.dart';
import '../net/call_api.dart';
import '../push/payload.dart';
import '../push/push_service.dart';
import '../web/bridge.dart';
import '../web/web_view.dart';
import 'config.dart';
import 'strings.dart';

class Coordinator {
  Coordinator({Api? api}) : api = api ?? Api() {
    callApi = CallApi(this.api);
    CallApi.platform = Platform.operatingSystem;
  }

  final Api api;
  late final CallApi callApi;
  final navigatorKey = GlobalKey<NavigatorState>();
  final notices = StreamController<String?>.broadcast();

  late final PushService push = PushService(api, onOpenPath: openPath, onForegroundNotice: _onForegroundNotice);

  static const _system = MethodChannel('mf/system');

  /// 앱이 앞에 있을 때 온 알림(3-3). 안드로이드는 휴대폰 위쪽 알림(소리 포함)으로 띄우고 누르면 그 화면으로(MainActivity showNotice).
  /// 통로가 없으면(예전 네이티브) 화면 아래 짧은 안내로.
  void _onForegroundNotice(String? title, String? body, String? path, String? tag) {
    if (Platform.isAndroid) {
      // tag(새 메시지 — 대화방마다): 같은 대화방의 위쪽 알림을 바꾼다(2026-12-27 — 서버가 FCM android.notification.tag에도 같은 값)
      unawaited(_system.invokeMethod<void>('showNotice', {'title': title ?? '', 'body': body ?? '', 'path': path, 'tag': tag}).catchError((Object _) => notices.add(title)));
      return;
    }
    notices.add(title);
  }

  /// 휴대폰 알림 허용 상태를 웹(앱 메뉴 알림 칸)에 알린다 — 웹이 물을 때와 앱이 앞으로 돌아올 때(설정에서 바꾸고 돌아옴).
  Future<void> sendPushState() async {
    final c = web;
    if (c == null) return;
    bool? granted;
    try {
      granted = await _system.invokeMethod<bool>('notificationsEnabled');
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
    if (granted != null) await sendToWeb(c, pushStateEvent(granted: granted));
  }
  late final RingService ring = RingService(
    RingHandlers(onAccept: _onRingAccept, onEnded: _onRingEnded, onMute: _onRingMute),
    isForeground: () => WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
  );

  /// 웹이 알려 준 로그인한 사람의 역할(null = 로그인 아님). 울림으로 앱이 켜졌을 때는 아직 모를 수 있다.
  Role? role;
  WebViewController? web;
  CallController? call;
  String? _pendingPath;

  Future<void> start() async {
    // 위쪽 알림을 눌러 앱이 앞에 옴(안드로이드) → 그 화면. 경로는 다시 거른다.
    _system.setMethodCallHandler((call) async {
      if (call.method == 'openPath') {
        final p = safePathOf(call.arguments);
        if (p != null) openPath(p);
      }
    });
    if (Platform.isAndroid) {
      try {
        final p = safePathOf(await _system.invokeMethod<String>('takePendingPath'));
        if (p != null) openPath(p);
      } on MissingPluginException {
        // 통로 없음
      }
    }
    ring.start();
    await push.start();
    await ring.cleanUpOnStart(inCallId: call?.phoneCallId);
  }

  void attachWeb(WebViewController c) {
    web = c;
    final p = _pendingPath;
    _pendingPath = null;
    if (p != null) openPath(p);
  }

  void onWebMessage(WebMessage m) {
    switch (m) {
      case SessionMessage(:final role):
        final was = this.role;
        this.role = role;
        if (role != null) {
          unawaited(push.register());
          if (was == null) unawaited(push.askPermissions());
        }
      case LoggingOutMessage():
        unawaited(_beforeLogout());
      case OpenCallMessage():
        final r = role;
        if (r == null) return;
        _openCall(CallContext(
          classSessionId: m.classSessionId,
          partnerName: m.partnerName,
          role: r,
          startsAt: m.startsAt,
          closesAt: m.closesAt,
        ));
      case ClosePanelMessage():
        closePanel?.call();
      case ReportedMessage(:final classSessionId):
        final c = call;
        if (c != null && c.ctx.classSessionId == classSessionId) unawaited(c.endAfterReport());
      case AskPushStateMessage():
        unawaited(sendPushState());
      case OpenNotificationSettingsMessage():
        unawaited(_system.invokeMethod<void>('openNotificationSettings').catchError((Object _) {}));
      case OpenFileMessage():
        unawaited(_openFile(m));
    }
  }

  /// 통화 중 칸(S06)의 웹 — 칸 안 대화방에서 누른 파일이 열리지 않으면 그 칸에도 알린다(call_screen이 넣고 뺀다).
  WebViewController? panelWeb;

  /// 웹 화면들에 "사람에게 보이는가"를 알린다(2026-12-27 새 메시지마다 알림 — 웹 pageShown.ts). 앱이 앞(resumed)일 때만 보임.
  /// 전체 화면 웹은 통화 화면이 덮는 동안 안 보임, 통화 중 칸 웹은 앱이 앞이면 보임. 앱이 앞/뒤로 갈 때·통화 화면이 열리고 닫힐 때·웹 화면을 다 불러왔을 때 부른다
  /// (웹은 새로 불러오면 "보임"으로 시작하므로 다시 알려야 한다).
  void syncVisibility() {
    final fg = WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    final w = web;
    if (w != null) unawaited(sendToWeb(w, visibilityEvent(visible: fg && call == null)).catchError((Object _) {}));
    final p = panelWeb;
    if (p != null) unawaited(sendToWeb(p, visibilityEvent(visible: fg)).catchError((Object _) {}));
  }

  /// 대화방 파일 열기(2026-12-27 C) — 같은 쿠키로 앱 임시 폴더에 받은 뒤 휴대폰의 기본 앱으로(안드로이드: 앱 안 파일 제공 부품 + 보기 요청,
  /// 아이폰: 미리보기). 받기·열기가 안 되면 웹에 fileOpenFailed. 받은 파일은 다음 열기 때 지운다(임시 폴더 — 휴대폰이 정리해도 됨).
  Future<void> _openFile(OpenFileMessage m) async {
    var ok = false;
    try {
      // 받을 곳 = 앱 임시 폴더의 mf_files(안드로이드 MfFileProvider가 이 폴더만 넘긴다). 네이티브가 모르면 dart 임시 폴더
      final base = await _system.invokeMethod<String>('cacheDir').catchError((Object _) => null) ?? Directory.systemTemp.path;
      final dir = Directory('${base.replaceFirst(RegExp(r'/+$'), '')}/mf_files');
      if (await dir.exists()) await dir.delete(recursive: true);
      final target = File('${dir.path}/${m.messageId}/${m.fileName}');
      final r = await api.downloadTo('/api/messages/file?messageId=${m.messageId}', target, maxBytes: messageFileMaxBytes);
      if (r.ok) ok = await _system.invokeMethod<bool>('openFile', {'path': target.path, 'mime': fileMimes[m.fileType]}) ?? false;
    } on MissingPluginException {
      ok = false;
    } on PlatformException {
      ok = false;
    } on FileSystemException {
      ok = false;
    }
    if (ok) return;
    for (final c in [web, panelWeb]) {
      if (c != null) unawaited(sendToWeb(c, fileOpenFailedEvent(m.messageId)).catchError((Object _) {}));
    }
  }

  /// 토큰을 지운 뒤(실패해도) 웹에 알린다 — 웹은 이것을 기다렸다가(최대 2.5초) 로그아웃한다(쿠키가 살아 있을 때 지우려고).
  Future<void> _beforeLogout() async {
    try {
      await push.unregister();
    } catch (_) {
      // 지우기 실패는 로그아웃을 막지 않는다 — 서버 발송 코드가 정지·로그아웃 계정의 토큰을 거른다(APP_PLAN 6장)
    }
    final c = web;
    if (c != null) await sendToWeb(c, tokensRemovedEvent());
  }

  /// 통화 화면이 띄운 칸(S06·S09)을 닫는 방법 — 화면이 열려 있을 때만 있다.
  VoidCallback? closePanel;

  /// 알림을 누름·통화 뒤 이동 — 통화 화면은 닫지 않는다(통화 중이면 칸 위에서 보지 않고 전체 웹으로 감 = 통화 화면 뒤).
  void openPath(String path) {
    final c = web;
    final origin = AppConfig.webOrigin;
    if (c == null || origin == null) {
      _pendingPath = path;
      return;
    }
    if (call == null) navigatorKey.currentState?.popUntil((r) => r.isFirst);
    unawaited(c.loadRequest(origin.resolve(path)));
  }

  void afterCall(String classSessionId, AfterCallAction action) {
    navigatorKey.currentState?.popUntil((r) => r.isFirst);
    final c = web;
    if (c != null) unawaited(sendToWeb(c, afterCallEvent(classSessionId, action)));
  }

  void _onRingAccept(RingPayload r, {required bool foreground}) {
    final existing = call;
    if (existing != null) {
      // 이미 그 수업 통화 화면이면 그대로, 다른 통화가 열려 있으면 새 울림을 끝낸다(동시에 두 통화 없음).
      if (existing.ctx.classSessionId != r.classSessionId) unawaited(endPhoneCall(r.ringId));
      return;
    }
    // 역할을 아직 모르면(꺼진 앱이 울림으로 켜짐 — 웹이 아직 안 뜸) 학생 문구(한·태 병기)로 — 양쪽 다 읽을 수 있다.
    final ctx = CallContext(
      classSessionId: r.classSessionId,
      partnerName: r.callerName,
      role: role ?? Role.student,
      startsAt: r.startsAt,
      closesAt: r.closesAt,
      ringId: r.ringId,
    );
    // 앱이 앞에 있으면 S02(미리보기)를 거치고(화면정의서 S03), 잠긴 기기에서 받았으면 미리보기를 볼 수 없으니
    // 소리로만 바로 들어간다 — 카메라는 앱을 연 뒤 직접 켠다(미성년 학생 카메라가 미리보기 없이 켜지지 않게, docs/APP_PLAN.md 7장).
    _openCall(ctx, autoJoinAudioOnly: !foreground);
  }

  void _onRingEnded(String ringId) {
    final c = call;
    // 울림 통화·앱이 등록한 통화(웹 입장 — 알림줄 "통화 중"의 끝내기) 모두. 다시 잇는 중에도 끝낼 수 있게.
    if (c != null && c.phoneCallId?.toLowerCase() == ringId.toLowerCase() && (c.room != null || c.phase == CallPhase.reconnecting)) unawaited(c.leave());
  }

  void _onRingMute(String ringId, bool muted) => unawaited(call?.applyMute(muted, callId: ringId));

  void _openCall(CallContext ctx, {bool autoJoinAudioOnly = false}) {
    if (call != null) return;
    final c = CallController(ctx, callApi);
    call = c;
    final nav = navigatorKey.currentState;
    if (nav == null) {
      call = null;
      return;
    }
    syncVisibility(); // 통화 화면이 전체 화면 웹을 덮는다
    unawaited(nav
        .push(PageRouteBuilder<void>(
          pageBuilder: (_, _, _) => CallScreen(controller: c, coordinator: this, autoJoinAudioOnly: autoJoinAudioOnly),
          transitionDuration: Duration.zero,
        ))
        .then((_) {
      if (identical(call, c)) call = null;
      c.dispose();
      syncVisibility();
    }));
  }
}
