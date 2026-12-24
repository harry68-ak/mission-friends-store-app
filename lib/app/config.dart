// 빌드할 때 넣는 값(--dart-define-from-file=저장소 밖 파일). 값은 저장소에 두지 않는다(docs/APP_PLAN.md 5장).
//   MF_WEB_URL      앱이 띄우는 웹 주소(https). 시험 빌드는 시험 DB에 붙은 주소만 — 운영 주소 빌드는 출시 직전에 따로.
//   MF_FB_*         안드로이드 Firebase(FCM) 설정. 없으면 안드로이드 푸시만 꺼진 채로 앱이 뜬다(아이폰은 Firebase를 쓰지 않음).
import 'package:firebase_core/firebase_core.dart';

class AppConfig {
  AppConfig._();

  static const webUrl = String.fromEnvironment('MF_WEB_URL');

  static const firebaseOptions = FirebaseOptions(
    apiKey: String.fromEnvironment('MF_FB_API_KEY'),
    appId: String.fromEnvironment('MF_FB_APP_ID'),
    messagingSenderId: String.fromEnvironment('MF_FB_SENDER_ID'),
    projectId: String.fromEnvironment('MF_FB_PROJECT_ID'),
  );

  static bool get firebaseConfigured => firebaseOptions.apiKey.isNotEmpty && firebaseOptions.appId.isNotEmpty;

  /// 웹 주소의 출처(scheme://host[:port]). 주소가 없거나 https가 아니면 null — 앱은 "연결할 주소가 없어요" 화면만 보인다.
  /// localhost(http)는 개발 PC 시험(adb reverse)용으로만 허용한다.
  static Uri? get webOrigin => originOf(webUrl);

  static Uri? originOf(String raw) {
    final u = Uri.tryParse(raw.trim());
    if (u == null || u.host.isEmpty) return null;
    final local = u.host == 'localhost' || u.host == '127.0.0.1';
    if (u.scheme != 'https' && !(local && u.scheme == 'http')) return null;
    return Uri(scheme: u.scheme, host: u.host, port: u.hasPort ? u.port : null);
  }
}
