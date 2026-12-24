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
 * 2. 알림 종류 "메시지·수업 알림"(mf_message). "수업 통화 울림"은 울림 패키지가 만든다(lib/incoming/ring_service.dart).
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
    }

    companion object {
        private const val TAG = "MF_APP"
        private const val WAKE_MS = 15_000L
        const val CHANNEL_MESSAGE = "mf_message"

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
