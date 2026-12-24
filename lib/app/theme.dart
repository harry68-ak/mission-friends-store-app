// 색은 웹 저장소 src/app/globals.css의 디자인 토큰과 같은 값(CLAUDE.md 7항 — 화면마다 새 스타일을 만들지 않음).
// 웹 토큰이 바뀌면 여기도 같이 고친다(두 곳 관리 범위 — 스파이크 8-2 12번, docs/APP_PLAN.md 8장).
import 'package:material_ui/material_ui.dart';

class Mf {
  Mf._();
  static const ink = Color(0xFF1F2421);
  static const inkSoft = Color(0xFF5C6462);
  static const paper = Color(0xFFFBFAF7);
  static const surface = Color(0xFFFFFFFF);
  static const line = Color(0xFFC9C4BA);
  static const accent = Color(0xFF2F6B5F);
  static const warn = Color(0xFF9C5527);
  static const danger = Color(0xFFA33A33);
  static const callBg = Color(0xFF151816);
}

ThemeData mfTheme() => ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: Mf.accent, primary: Mf.accent, error: Mf.danger, surface: Mf.surface),
      scaffoldBackgroundColor: Mf.paper,
      useMaterial3: true,
    );
