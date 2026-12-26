// 앱(네이티브 부분)이 서버(웹 저장소의 /api/*)를 부르는 길 — F3(b) 결정(docs/APP_PLAN.md 2장):
// WebView와 **같은 쿠키 저장소**를 쓴다. 보낼 때 그 저장소의 로그인 쿠키를 붙이고, 서버가 돌려준 Set-Cookie(로그인 유지 갱신)는
// 다시 그 저장소에 넣는다 — 웹 탭 하나가 더 있는 것과 같아, 서버 입구는 지금 그대로(getSessionUser) 사람을 확인한다.
// 쿠키 값은 화면·기록에 찍지 않는다.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../app/config.dart';

/// 네이티브 쿠키 저장소(안드로이드 CookieManager · 아이폰 WKHTTPCookieStore). 시험에서는 바꿔 끼운다.
abstract class CookieStore {
  Future<String> cookieHeader(Uri url);
  Future<void> saveSetCookies(Uri url, List<String> setCookies);
  Future<void> flush();
}

class NativeCookieStore implements CookieStore {
  static const _ch = MethodChannel('mf/cookies');

  @override
  Future<String> cookieHeader(Uri url) async => (await _ch.invokeMethod<String>('get', {'url': url.toString()})) ?? '';

  @override
  Future<void> saveSetCookies(Uri url, List<String> setCookies) async {
    if (setCookies.isEmpty) return;
    await _ch.invokeMethod<void>('set', {'url': url.toString(), 'cookies': setCookies});
  }

  @override
  Future<void> flush() => _ch.invokeMethod<void>('flush');
}

class ApiResult {
  const ApiResult(this.status, this.body);

  /// 0 = 서버에 닿지 못함(연결·시간 초과)
  final int status;
  final Map<String, Object?>? body;

  bool get ok => status == 200;
  bool get unauthorized => status == 401;
  bool get network => status == 0;

  /// 403 { error: "denied", reason? } 의 화면 값(서버 callRules의 표). 없으면 null.
  String? get deniedReason => status == 403 && body?['reason'] is String ? body!['reason'] as String : null;
}

class Api {
  Api({CookieStore? cookies, Uri? origin, HttpClient? client})
      : _cookies = cookies ?? NativeCookieStore(),
        _origin = origin ?? AppConfig.webOrigin,
        _client = client ?? (HttpClient()..connectionTimeout = const Duration(seconds: 10));

  final CookieStore _cookies;
  final Uri? _origin;
  final HttpClient _client;

  static const timeout = Duration(seconds: 15);
  static const userAgent = 'MissionFriendsApp/0.1';

  Future<ApiResult> post(String path, Map<String, Object?> json) => _send('POST', path, json);

  /// 읽기 입구(통화 시간·부르기 상태 — 2026-12-26). 몸 없이 같은 쿠키·시간 제한으로.
  Future<ApiResult> get(String path) => _send('GET', path, null);

  Future<ApiResult> _send(String method, String path, Map<String, Object?>? json) async {
    final origin = _origin;
    if (origin == null) return const ApiResult(0, null);
    final url = origin.resolve(path);
    try {
      final req = await _client.openUrl(method, url).timeout(timeout);
      req.followRedirects = false;
      if (json != null) req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      req.headers.set(HttpHeaders.userAgentHeader, userAgent);
      final cookie = await _cookies.cookieHeader(url);
      if (cookie.isNotEmpty) req.headers.set(HttpHeaders.cookieHeader, cookie);
      if (json != null) req.add(utf8.encode(jsonEncode(json)));
      final res = await req.close().timeout(timeout);
      final setCookies = res.headers[HttpHeaders.setCookieHeader] ?? const <String>[];
      // 갱신된 로그인 쿠키를 응답 본문보다 먼저 저장 — 본문 읽기가 실패해도 새 쿠키를 잃지 않게(옛 갱신 열쇠는 이미 쓰였다).
      await _cookies.saveSetCookies(url, setCookies);
      final text = await utf8.decodeStream(res).timeout(timeout);
      return ApiResult(res.statusCode, decodeBody(text));
    } on TimeoutException {
      return const ApiResult(0, null);
    } on SocketException {
      return const ApiResult(0, null);
    } on HttpException {
      return const ApiResult(0, null);
    } on HandshakeException {
      return const ApiResult(0, null);
    }
  }
}

/// 파일 받기 결과(2026-12-27 C 메신저 파일) — 0 = 서버에 닿지 못함, 200이면 file에 다 받음.
class DownloadResult {
  const DownloadResult(this.status, [this.file]);
  final int status;
  final File? file;
  bool get ok => status == 200 && file != null;
}

extension ApiDownload on Api {
  /// GET [path]를 같은 쿠키로 받아 [target]에 쓴다(흘려 받기 — 10MB 파일을 메모리에 다 올리지 않음).
  /// [maxBytes]를 넘으면 멈추고 지운다(서버 상한과 같은 값 — 터무니없는 응답으로 저장 공간을 채우지 않게). 실패하면 받던 파일을 지운다.
  Future<DownloadResult> downloadTo(String path, File target, {required int maxBytes, Duration timeout = const Duration(seconds: 60)}) async {
    final origin = _origin;
    if (origin == null) return const DownloadResult(0);
    final url = origin.resolve(path);
    IOSink? sink;
    try {
      final req = await _client.getUrl(url).timeout(Api.timeout);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.userAgentHeader, Api.userAgent);
      final cookie = await _cookies.cookieHeader(url);
      if (cookie.isNotEmpty) req.headers.set(HttpHeaders.cookieHeader, cookie);
      final res = await req.close().timeout(Api.timeout);
      await _cookies.saveSetCookies(url, res.headers[HttpHeaders.setCookieHeader] ?? const <String>[]);
      if (res.statusCode != 200) {
        await res.drain<void>();
        return DownloadResult(res.statusCode);
      }
      await target.parent.create(recursive: true);
      sink = target.openWrite();
      var got = 0;
      await for (final chunk in res.timeout(timeout)) {
        got += chunk.length;
        if (got > maxBytes) throw const HttpException('too_large');
        sink.add(chunk);
      }
      await sink.close();
      sink = null;
      return DownloadResult(200, target);
    } on Exception {
      await sink?.close();
      if (await target.exists()) await target.delete();
      return const DownloadResult(0);
    }
  }
}

Map<String, Object?>? decodeBody(String text) {
  if (text.isEmpty) return null;
  try {
    final j = jsonDecode(text);
    return j is Map<String, Object?> ? j : null;
  } on FormatException {
    return null;
  }
}
