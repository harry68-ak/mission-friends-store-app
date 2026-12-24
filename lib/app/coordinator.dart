// 앱 전체의 흐름 한 곳: 웹에서 온 말(bridge) · 울림 [받기] · 알림 누름 → 어느 화면을 열지.
import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../call/call_controller.dart';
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

  late final PushService push = PushService(api, onOpenPath: openPath, onForegroundNotice: (title, _) => notices.add(title));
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
    ring.start();
    await push.start();
    await ring.cleanUpOnStart(inCallId: call?.ctx.ringId);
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
    if (c != null && c.ctx.ringId?.toLowerCase() == ringId.toLowerCase() && c.room != null) unawaited(c.leave());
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
    unawaited(nav
        .push(PageRouteBuilder<void>(
          pageBuilder: (_, _, _) => CallScreen(controller: c, coordinator: this, autoJoinAudioOnly: autoJoinAudioOnly),
          transitionDuration: Duration.zero,
        ))
        .then((_) {
      if (identical(call, c)) call = null;
      c.dispose();
    }));
  }
}
