package app.missionfriends

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import android.provider.Settings
import android.view.WindowManager
import android.webkit.CookieManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID

/**
 * Flutter ↔ 안드로이드 통로 두 개.
 * - mf/cookies: WebView와 같은 쿠키 저장소(CookieManager)를 앱 네이티브 요청이 같이 쓴다(F3(b) — lib/net/api.dart).
 *   쿠키 값은 기록에 남기지 않는다.
 * - mf/system: 바깥 주소를 휴대폰 브라우저로 열기, 깨우기 잠금 풀기, 통화 화면 켜짐 유지(keepScreenOn), 알림 허용 상태·알림 설정 열기
 *   🔄통화 소리 경로(2026-12-28): callAudioRoute(id — 기본 스피커·이어폰 우선, 음량 버튼은 통화 소리)·callAudioStop — CallAudioRoute.kt
 *   (앱 메뉴 알림 칸 — 2026-12-26 3-2), 앱이 앞에 있을 때 온 알림을 위쪽 알림으로 띄우기(showNotice — 3-3)와 그 알림을 눌렀을 때
 *   열 경로를 Flutter로 넘기기(openPath). 경로는 Flutter가 다시 거른다(bridge.dart safePathOf).
 *   🔄대화방 파일(2026-12-27 C): pickDocument(휴대폰의 기본 문서 고르기 ACTION_OPEN_DOCUMENT — 저장소 전체 권한 없음, 고른 파일을 앱 임시 폴더에 복사),
 *   openFile(앱 임시 폴더의 받은 파일을 MfFileProvider 주소로 다른 앱에 넘김), cacheDir(받을 폴더).
 */
class MainActivity : FlutterActivity() {
    private var systemChannel: MethodChannel? = null
    private var pendingPath: String? = null
    private var pendingPick: MethodChannel.Result? = null
    private val callAudio by lazy { CallAudioRoute(this) }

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
                    showNotice(call.argument<String>("title") ?: "", call.argument<String>("body") ?: "", call.argument<String>("path"), call.argument<String>("tag"))
                    result.success(null)
                }
                "callAudioRoute" -> {
                    callAudio.route(call.argument<String>("id"))
                    result.success(null)
                }
                "callAudioStop" -> {
                    callAudio.stop()
                    result.success(null)
                }
                "cacheDir" -> result.success(cacheDir.absolutePath)
                "pickDocument" -> pickDocument(call.argument<List<String>>("mimes") ?: emptyList(), result)
                "openFile" -> result.success(openFile(call.argument<String>("path") ?: "", call.argument<String>("mime") ?: ""))
                "takePendingPath" -> {
                    result.success(pendingPath)
                    pendingPath = null
                }
                else -> result.notImplemented()
            }
        }
    }

    /** 앱이 앞에 있을 때 온 알림 — 위쪽 알림(소리 포함)으로. 누르면 이 화면이 앞에 오고 경로를 Flutter로 넘긴다. */
    private fun showNotice(title: String, body: String, path: String?, tag: String? = null) {
        if (title.isEmpty() && body.isEmpty()) return
        val open = Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
        if (path != null) open.putExtra(EXTRA_PATH, path)
        val id = (System.currentTimeMillis() and 0x7fffffff).toInt()
        val pi = PendingIntent.getActivity(this, id, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        @Suppress("DEPRECATION")
        val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(this, MainApplication.CHANNEL_NOTICE)
        else Notification.Builder(this).setPriority(Notification.PRIORITY_HIGH).setDefaults(Notification.DEFAULT_ALL)
        val n = b
            .setSmallIcon(R.drawable.ic_notification) // 정식 로고 v1.0 알림 작은 아이콘(흰색 실루엣, 2026-12-29)
            .setContentTitle(title)
            .setContentText(body)
            .setAutoCancel(true)
            .setContentIntent(pi)
            .build()
        try {
            val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
            // tag(새 메시지 — 대화방마다, 2026-12-27): 같은 tag의 알림을 바꾼다(번호 0 — FCM이 띄운 알림과 같은 이름이면 함께 바뀌기를 바람, 기기 미확인)
            if (tag != null) nm.notify(tag, 0, n) else nm.notify(id, n)
        } catch (_: SecurityException) {
            // 알림 권한 없음 — 띄우지 않는다
        }
    }

    /** 문서 하나 고르기 — 고르면 앱 임시 폴더(picked)에 복사한 파일 경로, 안 고르면 null. 앞의 고르기가 끝나지 않았으면 그것을 null로 끝낸다. */
    private fun pickDocument(mimes: List<String>, result: MethodChannel.Result) {
        pendingPick?.success(null)
        pendingPick = result
        val types = mimes.filter { MfFileProvider.mimeOf("x." + extOf(it)) == it }.ifEmpty { ALL_DOC_MIMES }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(if (types.size == 1) types[0] else "*/*")
            .putExtra(Intent.EXTRA_MIME_TYPES, types.toTypedArray())
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, false)
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQ_PICK_DOCUMENT)
        } catch (_: ActivityNotFoundException) {
            pendingPick = null
            result.success(null)
        }
    }

    @Deprecated("FlutterActivity가 Activity를 그대로 써서 결과도 이 길로 받는다")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQ_PICK_DOCUMENT) return
        val result = pendingPick ?: return
        pendingPick = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        // 복사는 뒤에서(10MB까지 — 넘으면 상한 + 1바이트에서 멈춰, 웹이 크기를 보고 "10MB까지 보낼 수 있어요"를 띄운다)
        Thread {
            val path = try {
                copyPicked(uri)
            } catch (_: Exception) {
                null
            }
            runOnUiThread { result.success(path) }
        }.start()
    }

    private fun copyPicked(uri: Uri): String? {
        var name = "file"
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst() && !c.isNull(0)) name = c.getString(0)
        }
        name = name.replace(Regex("[\\u0000-\\u001f\\u007f/\\\\:*?\"<>|]"), "").trim().ifEmpty { "file" }.take(120)
        val dir = File(File(cacheDir, "picked"), UUID.randomUUID().toString())
        File(cacheDir, "picked").deleteRecursively() // 앞서 고른 파일은 이미 웹이 읽었다
        dir.mkdirs()
        val out = File(dir, name)
        contentResolver.openInputStream(uri)?.use { input ->
            out.outputStream().use { o ->
                val buf = ByteArray(64 * 1024)
                var total = 0L
                while (true) {
                    val n = input.read(buf)
                    if (n < 0) break
                    val room = (MAX_PICK_BYTES + 1 - total).toInt()
                    if (room <= 0) break
                    o.write(buf, 0, minOf(n, room))
                    total += minOf(n, room)
                }
            }
        } ?: return null
        return out.absolutePath
    }

    /** 받은 파일을 다른 앱으로 — 앱 임시 폴더 mf_files 아래 파일만. 열 앱이 없으면 false(웹에 "열지 못했어요"). */
    private fun openFile(path: String, mime: String): Boolean {
        val root = MfFileProvider.rootOf(cacheDir)
        val f = File(path).canonicalFile
        if (!f.path.startsWith(root.path + File.separator) || !f.isFile || MfFileProvider.mimeOf(f.name) != mime) return false
        val builder = Uri.Builder().scheme("content").authority("$packageName.mffiles")
        f.relativeTo(root).path.split(File.separator).forEach { builder.appendPath(it) }
        val view = Intent(Intent.ACTION_VIEW)
            .setDataAndType(builder.build(), mime)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            startActivity(view)
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }

    private fun extOf(mime: String): String = when (mime) {
        "application/pdf" -> "pdf"
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document" -> "docx"
        "application/vnd.openxmlformats-officedocument.presentationml.presentation" -> "pptx"
        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" -> "xlsx"
        else -> ""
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
        private const val REQ_PICK_DOCUMENT = 4101
        /** 웹 MESSAGE_FILE_LIMITS.maxBytes와 같은 값(넘는 파일은 상한 + 1바이트까지만 복사 — 웹이 크기로 막는다) */
        private const val MAX_PICK_BYTES = 10L * 1024 * 1024
        private val ALL_DOC_MIMES = listOf(
            "application/pdf",
            "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
            "application/vnd.openxmlformats-officedocument.presentationml.presentation",
            "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        )
    }
}
