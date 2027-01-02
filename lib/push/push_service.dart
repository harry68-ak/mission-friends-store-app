// 푸시 토큰 등록과 알림 누름(S11). 안드로이드 = FCM(울림은 데이터 알림, 메시지 등은 알림 종류 mf_message),
// 아이폰 = 애플 푸시 직접(일반 알림 토큰 + VoIP 토큰 — 둘 다 네이티브 AppDelegate.swift가 받아 통로 mf/push로 넘김).
// 토큰 원문은 화면·기록에 찍지 않는다.
//
// 서버 쪽(웹 저장소 — 아직 없음, docs/APP_PLAN.md 6장): POST /api/app/push-token { platform, tokens:[{kind, token}], appVersion }
// (로그인 쿠키로 사람 확인), POST /api/app/push-token/remove { tokens }(로그아웃 직전 — 토큰을 아는 기기만 지울 수 있음).
// 서버가 없을 때(404)는 등록을 건너뛰고 다음에 웹이 다시 로그인 상태를 알릴 때 또 시도한다.
import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';

import '../app/config.dart';
import '../incoming/ring_service.dart';
import '../net/api.dart';
import 'payload.dart';

enum TokenKind { fcm, apns, voip }

class PushToken {
  const PushToken(this.kind, this.token);
  final TokenKind kind;
  final String token;

  Map<String, String> toJson() => {'kind': kind.name, 'token': token};
}

/// 등록 요청 몸. 빈 토큰은 뺀다.
Map<String, Object?> registerBody(List<PushToken> tokens, {required String platform, required String appVersion}) => {
      'platform': platform,
      'tokens': [for (final t in tokens) if (t.token.isNotEmpty) t.toJson()],
      'appVersion': appVersion,
    };

/// 안드로이드 꺼진 앱·뒤에 있는 앱의 FCM 처리 — 화면 없는 실행 공간에서 돈다(스파이크 8-4 "꺼진 앱의 푸시 받기").
@pragma('vm:entry-point')
Future<void> onBackgroundMessage(RemoteMessage message) async {
  await Firebase.initializeApp(options: AppConfig.firebaseOptions);
  final ring = parseRing(message.data);
  if (ring != null) await showRing(ring);
}

class PushService {
  PushService(this._api, {required this.onOpenPath, required this.onForegroundNotice});

  final Api _api;

  /// 알림을 눌러 앱이 열림 → 그 웹 경로(S11 "누르면")
  final void Function(String path) onOpenPath;

  /// 앱이 앞에 있을 때 온 메시지 알림(휴대폰이 알림을 띄우지 않음) — 화면 위 짧은 안내
  final void Function(String? title, String? body, String? path, String? tag) onForegroundNotice;

  static const _ch = MethodChannel('mf/push');
  /// 서버(앱 푸시 토큰)에 보내는 앱 판 — pubspec.yaml의 version 앞부분과 같아야 한다(2026-12-31 — 0.1.1에 멈춰 있었음).
  /// 판을 올릴 때 함께 바꾼다. test/app_version_test.dart가 둘이 다르면 실패시킨다(새 패키지 없이 — package_info_plus는 쓰지 않음).
  static const appVersion = '0.1.7';
  final _subs = <StreamSubscription<Object?>>[];
  List<PushToken> _registered = const [];

  bool get firebaseReady => Platform.isAndroid && Firebase.apps.isNotEmpty;

  Future<void> start() async {
    if (Platform.isIOS) {
      _ch.setMethodCallHandler((call) async {
        if (call.method == 'opened') {
          final data = (call.arguments as Map?)?.map((k, v) => MapEntry('$k', v)) ?? const <String, Object?>{};
          final path = openPathOf(data);
          if (path != null) onOpenPath(path);
        }
      });
      final launched = await _ch.invokeMapMethod<String, Object?>('launchNotification');
      final path = launched == null ? null : openPathOf(launched);
      if (path != null) onOpenPath(path);
      return;
    }
    if (!firebaseReady) return;
    _subs.add(FirebaseMessaging.onMessage.listen((m) {
      final ring = parseRing(m.data);
      if (ring != null) {
        unawaited(showRing(ring));
        return;
      }
      onForegroundNotice(m.notification?.title, m.notification?.body, openPathOf(m.data), noticeTagOf(m.data));
    }));
    _subs.add(FirebaseMessaging.onMessageOpenedApp.listen((m) {
      final path = openPathOf(m.data);
      if (path != null) onOpenPath(path);
    }));
    final initial = await FirebaseMessaging.instance.getInitialMessage();
    final path = initial == null ? null : openPathOf(initial.data);
    if (path != null) onOpenPath(path);
  }

  /// 알림 권한을 묻는다(안드로이드 13+ 알림, 아이폰 일반 알림). 전체 화면 울림 권한(안드로이드 14+)은 따로.
  Future<void> askPermissions() async {
    if (Platform.isIOS) {
      await _ch.invokeMethod<void>('requestAuthorization');
      return;
    }
    if (!firebaseReady) return;
    await FirebaseMessaging.instance.requestPermission();
    // 안드로이드 14+: 잠긴 화면 전체 화면 울림은 따로 허용이 필요하다(설정 화면이 열림 — 스파이크 4-2).
    if (!await FlutterCallkitIncoming.canUseFullScreenIntent()) await FlutterCallkitIncoming.requestFullIntentPermission();
  }

  Future<List<PushToken>> _tokens() async {
    if (Platform.isIOS) {
      final m = await _ch.invokeMapMethod<String, Object?>('tokens') ?? const {};
      return [
        if (m['apns'] is String) PushToken(TokenKind.apns, m['apns'] as String),
        if (m['voip'] is String) PushToken(TokenKind.voip, m['voip'] as String),
      ];
    }
    if (!firebaseReady) return const [];
    // firebase_messaging 17은 getToken을 사용 중단으로 표시했지만, FCM v1 보내기 대상은 등록 토큰이라 토큰을 쓴다(스파이크 4-2).
    // ignore: deprecated_member_use
    final t = await FirebaseMessaging.instance.getToken();
    return t == null ? const [] : [PushToken(TokenKind.fcm, t)];
  }

  /// 웹이 "로그인 상태"를 알릴 때마다 부른다. 같은 토큰을 이미 올렸으면 다시 보내지 않는다.
  Future<void> register() async {
    final tokens = await _tokens();
    if (tokens.isEmpty || listEquals(tokens.map((t) => t.token).toList(), _registered.map((t) => t.token).toList())) return;
    final r = await _api.post('/api/app/push-token', registerBody(tokens, platform: Platform.operatingSystem, appVersion: appVersion));
    if (r.ok) _registered = tokens;
    if (kDebugMode && !r.ok) debugPrint('MF_PUSH 등록 실패 ${r.status}'); // 404 = 서버 입구 아직 없음
  }

  /// 웹이 로그아웃 직전(loggingOut) 또는 로그인 아님을 알릴 때 — 이 기기 토큰을 지운다.
  Future<void> unregister() async {
    final tokens = await _tokens();
    if (tokens.isEmpty) return;
    await _api.post('/api/app/push-token/remove', {'tokens': [for (final t in tokens) t.toJson()]});
    _registered = const [];
  }

  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
  }
}
