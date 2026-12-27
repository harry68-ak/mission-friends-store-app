// 앱의 첫 화면 = 웹 화면 전체(로그인·홈·일정·대화방 등 — 화면정의서 S01·S09~S16은 웹).
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../app/config.dart';
import '../app/coordinator.dart';
import '../app/strings.dart';
import '../app/theme.dart';
import 'web_view.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.coordinator});
  final Coordinator coordinator;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  WebViewController? _web;
  bool _failed = false;
  StreamSubscription<String?>? _notices;

  /// 홈에서 뒤로 버튼을 처음 누른 때 — 2초 안에 다시 누르면 앱을 닫는다(A1)
  DateTime? _backAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final origin = AppConfig.webOrigin;
    if (origin != null) {
      _web = buildWebController(
        origin: origin,
        onMessage: widget.coordinator.onWebMessage,
        onLoadState: (failed) {
          if (mounted && failed != _failed) setState(() => _failed = failed);
        },
        onPageFinished: widget.coordinator.syncVisibility,
      )..loadRequest(Uri.parse(AppConfig.webUrl));
      widget.coordinator.attachWeb(_web!);
    }
    _notices = widget.coordinator.notices.stream.listen((title) {
      if (!mounted || title == null || title.isEmpty) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(title)));
    });
  }

  /// 휴대폰 알림 설정에서 돌아오면 메뉴의 알림 칸이 바로 맞게(3-2)
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(widget.coordinator.sendPushState());
    // 화면이 꺼지거나 앱이 뒤로 가면 웹에 "안 보임" — 대화방을 보고 있음으로 치지 않게(2026-12-27)
    widget.coordinator.syncVisibility();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_notices?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final web = _web;
    return PopScope(
      canPop: false,
      // 안드로이드 뒤로 가기: 홈(isHomePath)이면 "한 번 더 누르면 종료돼요" → 2초 안에 다시 누르면 앱을 닫는다(2026-12-27 기기 시험 A1).
      // 그 밖의 화면은 예전 그대로 웹 안에서 뒤로. 통화가 이어지는 중(방에 있음)에는 닫지 않는다.
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || web == null) return;
        if (isHomePath(await web.currentUrl())) {
          _onBackAtHome();
          return;
        }
        if (await web.canGoBack()) await web.goBack();
      },
      // 밝은 화면 — 맨 위 상태 표시줄(시각·배터리)을 어두운 글자로(A3). 통화 화면은 자기 화면에서 흰 글자로 바꾸고, 닫히면 이 값으로 돌아온다.
      child: AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark.copyWith(statusBarColor: Colors.transparent),
      child: Scaffold(
        backgroundColor: Mf.paper,
        body: SafeArea(
          child: web == null
              ? Center(child: Text(T.noServer.ko))
              : Stack(children: [
                  WebViewWidget(controller: web),
                  if (_failed)
                    Positioned.fill(
                      child: ColoredBox(
                        color: Mf.paper,
                        child: Center(
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            Text(_txt(T.loadFailed), textAlign: TextAlign.center),
                            const SizedBox(height: 12),
                            FilledButton(onPressed: () => web.reload(), child: Text(_txt(T.retry))),
                          ]),
                        ),
                      ),
                    ),
                ]),
        ),
      ),
      ),
    );
  }

  /// 선생님은 한국어만, 학생·로그인 전(누구인지 모름)은 한·태
  String _txt(Txt x) => widget.coordinator.role == Role.volunteer ? x.ko : '${x.ko}\n${x.th}';

  void _onBackAtHome() {
    if (widget.coordinator.call?.room != null) return; // 통화 중에는 닫지 않는다
    final now = DateTime.now();
    final last = _backAt;
    if (last != null && now.difference(last) < const Duration(seconds: 2)) {
      unawaited(SystemNavigator.pop());
      return;
    }
    _backAt = now;
    final m = ScaffoldMessenger.of(context);
    m.hideCurrentSnackBar();
    m.showSnackBar(SnackBar(content: Text(_txt(T.exitAgain)), duration: const Duration(seconds: 2)));
  }
}
