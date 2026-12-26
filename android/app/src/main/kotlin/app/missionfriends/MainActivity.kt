package app.missionfriends

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.view.WindowManager
import android.webkit.CookieManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Flutter ↔ 안드로이드 통로 두 개.
 * - mf/cookies: WebView와 같은 쿠키 저장소(CookieManager)를 앱 네이티브 요청이 같이 쓴다(F3(b) — lib/net/api.dart).
 *   쿠키 값은 기록에 남기지 않는다.
 * - mf/system: 바깥 주소를 휴대폰 브라우저로 열기, 깨우기 잠금 풀기, 통화 화면 켜짐 유지(keepScreenOn), 알림 허용 상태·알림 설정 열기
 *   (앱 메뉴 알림 칸 — 2026-12-26 3-2), 앱이 앞에 있을 때 온 알림을 위쪽 알림으로 띄우기(showNotice — 3-3)와 그 알림을 눌렀을 때
 *   열 경로를 Flutter로 넘기기(openPath). 경로는 Flutter가 다시 거른다(bridge.dart safePathOf).
 */
class MainActivity : FlutterActivity() {
    private var systemChannel: MethodChannel? = null
    private var pendingPath: String? = null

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

        val system = MethodChannel(messenger, "mf/system")
        systemChannel = system
        system.setMethodCallHandler { call, result ->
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
                "keepScreenOn" -> {
                    if (call.argument<Boolean>("on") == true) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    result.success(null)
                }
                "notificationsEnabled" -> result.success((getSystemService(NOTIFICATION_SERVICE) as NotificationManager).areNotificationsEnabled())
                "openNotificationSettings" -> {
                    val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                    } else {
                        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
                    }
                    try {
                        startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    } catch (_: ActivityNotFoundException) {
                    }
                    result.success(null)
                }
                "showNotice" -> {
                    showNotice(call.argument<String>("title") ?: "", call.argument<String>("body") ?: "", call.argument<String>("path"))
                    result.success(null)
                }
                "takePendingPath" -> {
                    result.success(pendingPath)
                    pendingPath = null
                }
                else -> result.notImplemented()
            }
        }
    }

    /** 앱이 앞에 있을 때 온 알림 — 위쪽 알림(소리 포함)으로. 누르면 이 화면이 앞에 오고 경로를 Flutter로 넘긴다. */
    private fun showNotice(title: String, body: String, path: String?) {
        if (title.isEmpty() && body.isEmpty()) return
        val open = Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
        if (path != null) open.putExtra(EXTRA_PATH, path)
        val id = (System.currentTimeMillis() and 0x7fffffff).toInt()
        val pi = PendingIntent.getActivity(this, id, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        @Suppress("DEPRECATION")
        val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(this, MainApplication.CHANNEL_NOTICE)
        else Notification.Builder(this).setPriority(Notification.PRIORITY_HIGH).setDefaults(Notification.DEFAULT_ALL)
        val n = b
            .setSmallIcon(applicationInfo.icon)
            .setContentTitle(title)
            .setContentText(body)
            .setAutoCancel(true)
            .setContentIntent(pi)
            .build()
        try {
            (getSystemService(NOTIFICATION_SERVICE) as NotificationManager).notify(id, n)
        } catch (_: SecurityException) {
            // 알림 권한 없음 — 띄우지 않는다
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        deliverPath(intent)
    }

    private fun deliverPath(intent: Intent?) {
        val path = intent?.getStringExtra(EXTRA_PATH) ?: return
        intent.removeExtra(EXTRA_PATH)
        val ch = systemChannel
        if (ch == null) pendingPath = path else ch.invokeMethod("openPath", path)
    }

    override fun onResume() {
        super.onResume()
        // 화면이 앞에 왔다 = 사람이 앱을 보고 있다 → 시작 때 잡은 깨우기 잠금은 필요 없다.
        MainApplication.releaseWakeLock()
    }

    override fun onPostResume() {
        super.onPostResume()
        deliverPath(intent)
    }

    override fun onPause() {
        // 로그인 쿠키를 디스크에 남긴다 — 앱이 뒤에서 꺼져도 다음에 로그인이 유지되게.
        CookieManager.getInstance().flush()
        super.onPause()
    }

    companion object {
        private const val EXTRA_PATH = "mf_open_path"
    }
}
