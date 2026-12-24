package app.missionfriends

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.webkit.CookieManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Flutter ↔ 안드로이드 통로 두 개.
 * - mf/cookies: WebView와 같은 쿠키 저장소(CookieManager)를 앱 네이티브 요청이 같이 쓴다(F3(b) — lib/net/api.dart).
 *   쿠키 값은 기록에 남기지 않는다.
 * - mf/system: 바깥 주소를 휴대폰 브라우저로 열기, 깨우기 잠금 풀기.
 */
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, "mf/cookies").setMethodCallHandler { call, result ->
            val cm = CookieManager.getInstance()
            when (call.method) {
                "get" -> result.success(cm.getCookie(call.argument<String>("url") ?: "") ?: "")
                "set" -> {
                    val url = call.argument<String>("url") ?: ""
                    val cookies = call.argument<List<String>>("cookies") ?: emptyList()
                    for (c in cookies) cm.setCookie(url, c)
                    cm.flush()
                    result.success(null)
                }
                "flush" -> {
                    cm.flush()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, "mf/system").setMethodCallHandler { call, result ->
            when (call.method) {
                "openExternal" -> {
                    val uri = Uri.parse(call.argument<String>("url") ?: "")
                    if (uri.scheme == "https" || uri.scheme == "http") {
                        try {
                            startActivity(Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        } catch (_: ActivityNotFoundException) {
                        }
                    }
                    result.success(null)
                }
                "releaseWakeLock" -> {
                    MainApplication.releaseWakeLock()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onResume() {
        super.onResume()
        // 화면이 앞에 왔다 = 사람이 앱을 보고 있다 → 시작 때 잡은 깨우기 잠금은 필요 없다.
        MainApplication.releaseWakeLock()
    }

    override fun onPause() {
        // 로그인 쿠키를 디스크에 남긴다 — 앱이 뒤에서 꺼져도 다음에 로그인이 유지되게.
        CookieManager.getInstance().flush()
        super.onPause()
    }
}
