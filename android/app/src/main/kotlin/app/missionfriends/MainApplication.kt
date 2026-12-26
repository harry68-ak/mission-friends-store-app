package app.missionfriends

import android.app.Application
import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.PowerManager
import android.util.Log

/**
 * 앱 프로세스가 시작될 때:
 *
 * 1. 깨우기 잠금 15초(스파이크 8-4 "깨우기 잠금 15초", 스파이크 저장소 cb906f3 MainApplication.kt 25~37·52).
 *    잠긴 폰에서 푸시가 닿아 앱이 뜨면 FCM이 잡아 준 깨우기 잠금은 곧 풀리고, Flutter가 떠서 울림을 띄우기 전에 폰이 다시 잠들었다
 *    (스파이크 11-28: 1분 3회 실패 → 이 잠금으로 통과). Application.onCreate는 FCM 받는 부분보다 먼저 돈다.
 *    본개발(스파이크 8-2 4번): 울림이 뜨면 바로 풀고(Flutter → mf/system releaseWakeLock), 사람이 앱을 직접 열어 화면이 앞에 오면
 *    바로 푼다(MainActivity.onResume). 그 밖에는 15초 뒤 저절로 풀린다.
 * 2. 알림 종류 "미션프랜즈 알림"(mf_notice, 위쪽에 소리와 함께 — 예전 "메시지·수업 알림" mf_message는 남겨 둠). "수업 통화 울림"은 울림 패키지가 만든다(lib/incoming/ring_service.dart).
 */
class MainApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        try {
            val pm = getSystemService(POWER_SERVICE) as PowerManager
            val lock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "MissionFriends:startToRing")
            lock.setReferenceCounted(false)
            lock.acquire(WAKE_MS)
            wakeLock = lock
        } catch (e: Exception) {
            Log.e(TAG, "깨우기 잠금 실패 ${e.javaClass.simpleName}")
        }
        createChannels()
    }

    private fun createChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        val message = NotificationChannel(CHANNEL_MESSAGE, "메시지·수업 알림", NotificationManager.IMPORTANCE_DEFAULT)
        message.description = "새 메시지, 수업 10분 전, 상대가 기다림 등"
        nm.createNotificationChannel(message)
        // 메시지·수업 알림 — 위쪽에 소리와 함께(2026-12-26 3-3·결정 4: 기본 중요도라 아래 검은 줄로만 잠깐 보였다).
        // 알림 종류의 중요도는 만든 뒤 앱이 올릴 수 없어(안드로이드 규칙) 새 종류로 둔다. 서버(appPushMessage.ts)도 앱이 앞에 있을 때(showNotice)도 이 종류.
        // 위 mf_message는 예전 서버가 보내던 종류 — 판 0.1.0이 설치된 기기와 맞추려고 남겨 둔다.
        val notice = NotificationChannel(CHANNEL_NOTICE, "미션프랜즈 알림", NotificationManager.IMPORTANCE_HIGH)
        notice.description = "새 메시지, 수업 10분 전, 상대가 기다림 등"
        nm.createNotificationChannel(notice)
    }

    companion object {
        private const val TAG = "MF_APP"
        private const val WAKE_MS = 15_000L
        const val CHANNEL_MESSAGE = "mf_message"
        const val CHANNEL_NOTICE = "mf_notice"

        @Volatile
        private var wakeLock: PowerManager.WakeLock? = null

        fun releaseWakeLock() {
            val lock = wakeLock ?: return
            wakeLock = null
            try {
                if (lock.isHeld) lock.release()
            } catch (e: Exception) {
                Log.e(TAG, "깨우기 잠금 풀기 실패 ${e.javaClass.simpleName}")
            }
        }
    }
}
