// 웹 화면을 앱 안에 띄우는 부품 — F3(a) 결정(docs/APP_PLAN.md 2장): webview_flutter(공식 패키지) 하나로 전체 화면(웹 화면 전부)과
// 통화 중 칸(S06)을 같이 띄운다. 로그인 쿠키는 기기의 WebView 쿠키 저장소에 남아 앱을 다시 열어도 로그인이 유지된다
// (안드로이드는 앱이 뒤로 갈 때 저장 — MainActivity.kt flush).
// 지키는 것: 우리 웹 주소(출처) 밖으로는 WebView 안에서 이동하지 않고 휴대폰 브라우저로 연다 / 웹 화면의 카메라·마이크 요청은 거절한다
// (통화는 Flutter가 맡음 — 미성년 학생의 카메라가 웹 화면에서 켜지지 않게) / 사진 고르기(대화방 [사진])는 갤러리에서 한 장 /
// 🔄파일 고르기(대화방 [파일] — 2026-12-27 C)는 휴대폰의 기본 문서 고르기 화면(안드로이드 ACTION_OPEN_DOCUMENT — 저장소 전체 권한 없음).
// 아이폰은 WKWebView가 <input type=file>의 형식 목록으로 기본 파일 고르기를 스스로 연다(앱 코드 없음).
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import 'bridge.dart';

const _system = MethodChannel('mf/system');

/// 뒤로 버튼으로 앱을 닫을 수 있는 "홈" 화면인가 — 로그인 첫 화면(/)·학생/선생님 홈·매칭 대기(2026-12-27 기기 시험 A1).
/// 그 밖의 화면은 웹 안에서 뒤로(예전 그대로).
bool isHomePath(String? url) {
  final u = url == null ? null : Uri.tryParse(url);
  if (u == null || u.host.isEmpty) return false;
  final p = u.path.length > 1 && u.path.endsWith('/') ? u.path.substring(0, u.path.length - 1) : u.path;
  return const {'', '/', '/student/home', '/volunteer/home', '/student/wait', '/volunteer/wait'}.contains(p);
}

/// 웹 화면 불러오기 실패 중 사람이 볼 필요가 없는 것 — 아이폰의 "취소됨"(-999, 다른 주소로 바로 이동)·"막힘"(102, 우리가 이동을 막음).
bool ignorableLoadError(int code, {required bool ios}) => ios && (code == -999 || code == 102);

/// 같은 출처인가(scheme·host·port가 모두 같음).
bool sameOrigin(Uri a, Uri b) => a.scheme == b.scheme && a.host == b.host && a.port == b.port;

/// WebView 안에서 열어도 되는 주소인가 — 우리 출처이거나, 문서 안 빈 주소(about:blank)만.
bool allowInWebView(String url, Uri origin) {
  final u = Uri.tryParse(url);
  if (u == null) return false;
  if (u.scheme == 'about') return true;
  return sameOrigin(u, origin);
}

/// http(s) 바깥 주소는 휴대폰 브라우저로. 그 밖(intent:, javascript: 등)은 열지 않는다.
bool openExternally(String url) {
  final u = Uri.tryParse(url);
  return u != null && (u.scheme == 'https' || u.scheme == 'http') && u.host.isNotEmpty;
}

WebViewController buildWebController({
  required Uri origin,
  required void Function(WebMessage m) onMessage,
  void Function(bool failed)? onLoadState,
  void Function()? onPageFinished,
}) {
  final PlatformWebViewControllerCreationParams params = Platform.isIOS
      ? WebKitWebViewControllerCreationParams(allowsInlineMediaPlayback: true)
      : const PlatformWebViewControllerCreationParams();
  final c = WebViewController.fromPlatformCreationParams(
    params,
    onPermissionRequest: (req) => req.deny(),
  );
  c
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..addJavaScriptChannel('MFApp', onMessageReceived: (m) {
      final msg = parseWebMessage(m.message);
      if (msg != null) onMessage(msg);
    })
    ..setNavigationDelegate(NavigationDelegate(
      onNavigationRequest: (req) {
        if (allowInWebView(req.url, origin)) return NavigationDecision.navigate;
        if (openExternally(req.url)) _system.invokeMethod<void>('openExternal', {'url': req.url});
        return NavigationDecision.prevent;
      },
      onPageStarted: (_) => onLoadState?.call(false),
      onPageFinished: (_) => onPageFinished?.call(),
      onWebResourceError: (e) {
        if ((e.isForMainFrame ?? false) && !ignorableLoadError(e.errorCode, ios: Platform.isIOS)) onLoadState?.call(true);
      },
    ));
  final p = c.platform;
  if (p is AndroidWebViewController) {
    p.setMediaPlaybackRequiresUserGesture(true);
    p.setOnShowFileSelector(pickForWeb);
  }
  return c;
}

/// 고르기 종류 — 웹 입력칸의 형식 목록(accept)으로 정한다. 사진(image/*)·문서(우리 네 형식)·그 밖(고르지 않음).
enum PickKind { image, document, none }

PickKind pickKindOf(List<String> acceptTypes) {
  final types = acceptTypes.map((t) => t.trim().toLowerCase()).where((t) => t.isNotEmpty).toList();
  if (types.isEmpty || types.any((t) => t.startsWith('image/'))) return PickKind.image;
  if (types.any((t) => fileMimes.containsValue(t) || fileMimes.containsKey(t.replaceFirst('.', '')))) return PickKind.document;
  return PickKind.none;
}

/// 문서 고르기에 넘길 형식 이름 — 우리 네 형식 중 웹이 적은 것만(아무것도 없으면 네 형식 모두)
List<String> documentMimesOf(List<String> acceptTypes) {
  final want = <String>{};
  for (final raw in acceptTypes) {
    final t = raw.trim().toLowerCase();
    if (fileMimes.containsValue(t)) want.add(t);
    final ext = t.replaceFirst('.', '');
    if (fileMimes.containsKey(ext)) want.add(fileMimes[ext]!);
  }
  return want.isEmpty ? fileMimes.values.toList() : want.toList();
}

/// 안드로이드 WebView의 파일 고르기(<input type=file>). 사진은 갤러리에서 한 장(줄이기는 웹·서버 — S06 "보낼 때 자동으로 줄임"),
/// 문서는 휴대폰의 기본 문서 고르기에서 한 개(MainActivity pickDocument — 앱 임시 폴더에 복사한 파일 주소를 돌려준다).
Future<List<String>> pickForWeb(FileSelectorParams params) async {
  switch (pickKindOf(params.acceptTypes)) {
    case PickKind.image:
      final f = await ImagePicker().pickImage(source: ImageSource.gallery);
      return f == null ? const [] : [Uri.file(f.path).toString()];
    case PickKind.document:
      try {
        final path = await _system.invokeMethod<String>('pickDocument', {'mimes': documentMimesOf(params.acceptTypes)});
        return path == null ? const [] : [Uri.file(path).toString()];
      } on PlatformException {
        return const [];
      } on MissingPluginException {
        return const [];
      }
    case PickKind.none:
      return const [];
  }
}

Future<void> sendToWeb(WebViewController c, Map<String, Object?> detail) => c.runJavaScript(appEventScript(detail));
