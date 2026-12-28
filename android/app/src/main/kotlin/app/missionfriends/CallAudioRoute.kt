package app.missionfriends

import android.app.Activity
import android.content.Context
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.telecom.CallAudioState
import com.hiennv.flutter_callkit_incoming.CallkitConnection

/**
 * 통화 소리 경로(2026-12-28 기기 시험 — 안드로이드 0.1.2에서 상대 소리가 스피커가 아니라 귀에 대는 수화기로 나옴).
 *
 * 규칙: 기본은 스피커. 유선(USB 포함) 이어폰이 있으면 유선, 블루투스 이어폰이 있으면 블루투스. 빼면 다시 스피커.
 *
 * 왜 여기서 정하나: 통화는 패키지 flutter_callkit_incoming 3.1.6이 휴대폰 통화(텔레콤 자체 관리 통화)로 등록한다
 * — 울림 [받기]는 addNewIncomingCall, [수업 입장]은 placeCall(2026-12-26 8c0e397부터, 화면을 꺼도 통화가 이어지게).
 * 텔레콤에 등록된 통화는 텔레콤이 소리 경로를 정하는데, 패키지의 안드로이드 setAudioRoute는 아무것도 하지 않는다(원본 확인 —
 * reply.success만). 그래서 패키지가 공개한 CallkitConnection.find(id)로 그 통화를 찾아 Connection.setAudioRoute로 직접 정한다
 * (자체 관리 통화가 경로를 바꿀 때 쓰는 방법 — 안드로이드 문서, API 34부터 권장 안 함이지만 없어지지 않음).
 * 텔레콤 등록이 없으면(권한 없음·등록 실패) 아무것도 하지 않는다 — 그때는 LiveKit이 스피커를 고른다(앱의 setSpeakerOutputPreferred).
 *
 * 이어폰을 꽂거나 빼면 텔레콤이 경로를 다시 바꾸므로 기기 변화(AudioDeviceCallback)마다 다시 맞춘다. 텔레콤이 늦게 바꿀 수 있어
 * 바로 한 번 + 0.6초·1.5초 뒤에 한 번씩 더 본다(이미 맞으면 건드리지 않음).
 * 통화 동안 옆면 음량 버튼은 통화 소리(STREAM_VOICE_CALL)를 조절한다.
 */
class CallAudioRoute(private val activity: Activity) {
    private val audio = activity.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val handler = Handler(Looper.getMainLooper())
    private var callId: String? = null
    private var deviceCallback: AudioDeviceCallback? = null

    /** 통화 시작·다시 연결·앱이 앞으로 옴 — 경로를 다시 맞춘다. id는 휴대폰에 등록된 통화 id(없으면 null). */
    fun route(id: String?) {
        callId = id
        activity.volumeControlStream = AudioManager.STREAM_VOICE_CALL
        if (deviceCallback == null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val cb = object : AudioDeviceCallback() {
                override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) = applySoon()
                override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) = applySoon()
            }
            audio.registerAudioDeviceCallback(cb, handler)
            deviceCallback = cb
        }
        applySoon()
    }

    /** 통화 끝 — 기기 변화 듣기를 멈추고 음량 버튼을 원래대로. */
    fun stop() {
        callId = null
        handler.removeCallbacksAndMessages(null)
        deviceCallback?.let { audio.unregisterAudioDeviceCallback(it) }
        deviceCallback = null
        activity.volumeControlStream = AudioManager.USE_DEFAULT_STREAM_TYPE
    }

    private fun applySoon() {
        handler.removeCallbacksAndMessages(null)
        apply()
        handler.postDelayed({ apply() }, 600)
        handler.postDelayed({ apply() }, 1500)
    }

    private fun apply() {
        val id = callId ?: return
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return // 자체 관리 통화는 안드로이드 8부터
        val conn = CallkitConnection.find(id) ?: return
        @Suppress("DEPRECATION")
        val state = conn.callAudioState
        val want = pick(state?.supportedRouteMask ?: 0, outputsNow())
        if (state != null && state.route == want) return
        if (state != null && (state.supportedRouteMask and want) == 0) return
        try {
            @Suppress("DEPRECATION")
            conn.setAudioRoute(want)
        } catch (_: Exception) {
        }
    }

    private fun outputsNow(): Set<Int> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).map { it.type }.toSet() else emptySet()

    companion object {
        private val WIRED = setOf(AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES, 22 /* TYPE_USB_HEADSET(API 26) */)
        private val BLUETOOTH = setOf(AudioDeviceInfo.TYPE_BLUETOOTH_SCO, AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, 26 /* TYPE_BLE_HEADSET(API 31) */)

        /**
         * 고를 경로: 유선 > 블루투스 > 스피커. 텔레콤이 아는 경로(mask)를 먼저 보고, 텔레콤이 아직 모르면(꽂은 직후) 지금 연결된 기기로 본다.
         */
        fun pick(mask: Int, outputs: Set<Int>): Int = when {
            mask and CallAudioState.ROUTE_WIRED_HEADSET != 0 || outputs.any { it in WIRED } -> CallAudioState.ROUTE_WIRED_HEADSET
            mask and CallAudioState.ROUTE_BLUETOOTH != 0 || outputs.any { it in BLUETOOTH } -> CallAudioState.ROUTE_BLUETOOTH
            else -> CallAudioState.ROUTE_SPEAKER
        }
    }
}
