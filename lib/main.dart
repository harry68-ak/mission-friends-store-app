// 미션프랜즈 스토어 앱 — Flutter 껍데기 + 웹 화면, 통화·울림은 Flutter(웹 저장소 DECISIONS 2026-11-29 B안).
// 구조: docs/APP_PLAN.md. 웹 ↔ 앱 약속: docs/WEB_APP_BRIDGE.md.
import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:material_ui/material_ui.dart';

import 'app/config.dart';
import 'app/coordinator.dart';
import 'app/theme.dart';
import 'push/push_service.dart';
import 'web/home_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 아이폰은 Firebase를 쓰지 않는다 — 울림·알림 모두 애플 푸시를 네이티브(AppDelegate.swift)가 받는다(스파이크 7-2).
  if (Platform.isAndroid && AppConfig.firebaseConfigured) {
    await Firebase.initializeApp(options: AppConfig.firebaseOptions);
    FirebaseMessaging.onBackgroundMessage(onBackgroundMessage);
  }
  final coordinator = Coordinator();
  runApp(MfApp(coordinator: coordinator));
  WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(coordinator.start()));
}

class MfApp extends StatelessWidget {
  const MfApp({super.key, required this.coordinator});
  final Coordinator coordinator;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: '미션프랜즈',
        debugShowCheckedModeBanner: false,
        theme: mfTheme(),
        navigatorKey: coordinator.navigatorKey,
        home: HomeShell(coordinator: coordinator),
      );
}
