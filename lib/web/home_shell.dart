// 앱의 첫 화면 = 웹 화면 전체(로그인·홈·일정·대화방 등 — 화면정의서 S01·S09~S16은 웹).
import 'dart:async';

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

class _HomeShellState extends State<HomeShell> {
  WebViewController? _web;
  bool _failed = false;
  StreamSubscription<String?>? _notices;

  @override
  void initState() {
    super.initState();
    final origin = AppConfig.webOrigin;
    if (origin != null) {
      _web = buildWebController(
        origin: origin,
        onMessage: widget.coordinator.onWebMessage,
        onLoadState: (failed) {
          if (mounted && failed != _failed) setState(() => _failed = failed);
        },
      )..loadRequest(Uri.parse(AppConfig.webUrl));
      widget.coordinator.attachWeb(_web!);
    }
    _notices = widget.coordinator.notices.stream.listen((title) {
      if (!mounted || title == null || title.isEmpty) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(title)));
    });
  }

  @override
  void dispose() {
    unawaited(_notices?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final web = _web;
    return PopScope(
      canPop: false,
      // 안드로이드 뒤로 가기: 웹 안에서 뒤로, 더 갈 곳이 없으면 앱을 뒤로 보낸다(앱을 끄지 않음 — 울림을 받을 수 있게).
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || web == null) return;
        if (await web.canGoBack()) await web.goBack();
      },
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
                            Text('${T.loadFailed.ko}\n${T.loadFailed.th}', textAlign: TextAlign.center),
                            const SizedBox(height: 12),
                            FilledButton(onPressed: () => web.reload(), child: Text('${T.retry.ko} · ${T.retry.th}')),
                          ]),
                        ),
                      ),
                    ),
                ]),
        ),
      ),
    );
  }
}
