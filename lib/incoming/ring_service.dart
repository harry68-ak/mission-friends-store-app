// 울림(S03) — 안드로이드는 FCM 데이터 알림을 받아 여기서 전체 화면 울림을 띄우고, 아이폰은 VoIP 푸시를 네이티브(AppDelegate.swift)가
// 받아 CallKit 울림을 띄운다. [받기]·[거절]·소리 끔 사건은 두 기기 모두 이 파일로 온다.
// [거절]·안 받음은 상대에게 따로 알리지 않는다(B6) — 서버에 보내지 않는다.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';

import '../app/strings.dart';
import '../push/payload.dart';

/// 안드로이드: 울림을 띄운다(앞·뒤·꺼진 상태 공통). 늦게 왔거나 방이 닫힐 시각이면 띄우지 않는다.
Future<bool> showRing(RingPayload p, {DateTime? now}) async {
  final t = now ?? DateTime.now();
  if (!ringIsFresh(p, t)) return false;
  await FlutterCallkitIncoming.showCallkitIncoming(ringParams(p, receivedAt: t));
  // 울림이 떴으니 앱 시작 때 잡은 깨우기 잠금을 바로 푼다(스파이크 8-2 4번).
  await releaseWakeLock();
  return true;
}

CallKitParams ringParams(RingPayload p, {required DateTime receivedAt}) => CallKitParams(
      id: p.ringId,
      nameCaller: p.callerName,
      appName: T.appName,
      handle: T.ringHandle,
      type: 0,
      duration: ringDuration.inMilliseconds,
      extra: p.toExtra(receivedAt: receivedAt),
      // 놓친 울림은 알림으로 남기지 않는다(상대에게도 알리지 않음 — B6. 스파이크 8-2 7번은 화면정의서 S03에서 "알리지 않음").
      missedCallNotification: const NotificationParams(showNotification: false, isShowCallback: false),
      android: const AndroidParams(
        isCustomNotification: true,
        isShowLogo: false,
        isShowFullLockedScreen: true,
        ringtonePath: 'system_ringtone_default',
        backgroundColor: '#1F5F4A',
        actionColor: '#4CAF50',
        textColor: '#ffffff',
        // 알림 종류 둘 중 "통화 울림"(S11 — 휴대폰 설정에서 따로 보임). 메시지 알림은 MainApplication.kt의 mf_message.
        incomingCallNotificationChannelName: '수업 통화 울림',
        missedCallNotificationChannelName: '수업 통화 울림',
        isShowCallID: false,
        textAccept: '받기',
        textDecline: '거절',
      ),
      // 상대 값에 통화 정보를 묶어 넣지 않고(normalHandle 1), 최근 통화 목록에 남기지 않는다(스파이크 8-2 18번).
      // 소리 모드 videoChat — 울림을 받아 들어가도 아이폰 소리가 스피커로(기본 모드면 수화기, 2026-12-28 — call_audio.dart)
      ios: const IOSParams(normalHandle: 1, iconName: '', includesCallsInRecents: false, audioSessionMode: 'videoChat'),
    );

const _system = MethodChannel('mf/system');

Future<void> releaseWakeLock() async {
  if (!Platform.isAndroid) return;
  try {
    await _system.invokeMethod<void>('releaseWakeLock');
  } on MissingPluginException {
    // 화면 없는 실행 공간(꺼진 앱이 푸시로 뜸)에는 통로가 없다 — 깨우기 잠금은 15초 뒤 저절로 풀린다.
  }
}

/// 휴대폰 통화 하나를 id로 끝낸다. 아이폰은 패키지 endCall(id)가 VoIP 푸시 뒤 다른 통화를 끝낼 수 있어(스파이크 8-2 24번)
/// 네이티브가 CallKit에 그 id로 끝내기(CXEndCallAction)를 요청한다.
Future<void> endPhoneCall(String id) async {
  if (Platform.isIOS) {
    await _system.invokeMethod<void>('endCallById', {'id': id});
  } else {
    await FlutterCallkitIncoming.endCall(id);
  }
}

class RingHandlers {
  const RingHandlers({required this.onAccept, required this.onEnded, required this.onMute});

  /// [받기] — 앱이 앞에 있었는지(잠긴 아이폰에서 받으면 false)
  final void Function(RingPayload ring, {required bool foreground}) onAccept;
  final void Function(String ringId) onEnded;
  final void Function(String ringId, bool muted) onMute;
}

class RingService {
  RingService(this._h, {required this.isForeground});

  final RingHandlers _h;
  final bool Function() isForeground;
  StreamSubscription<CallEvent?>? _sub;

  void start() {
    _sub = FlutterCallkitIncoming.onEvent.listen((e) {
      switch (e) {
        case CallEventActionCallAccept(:final callKitParams):
          final ring = RingPayload.fromExtra(callKitParams.id, callKitParams.extra);
          if (ring == null) {
            unawaited(endPhoneCall(callKitParams.id));
          } else {
            _h.onAccept(ring, foreground: isForeground());
          }
        case CallEventActionCallToggleMute(:final id, :final isMuted):
          _h.onMute(id, isMuted);
        case CallEventActionCallEnded(:final callKitParams):
          _h.onEnded(callKitParams.id);
        case CallEventActionCallDecline(:final callKitParams):
          _h.onEnded(callKitParams.id);
        case CallEventActionCallTimeout(:final id):
          _h.onEnded(id);
        default:
          break;
      }
    });
  }

  /// 앱이 켜질 때 남은 통화 정리(payload.dart planCleanup). 받은 통화가 있으면 들어간다.
  Future<void> cleanUpOnStart({String? inCallId}) async {
    final active = await FlutterCallkitIncoming.activeCalls();
    if (active.isEmpty) return;
    final calls = [
      for (final c in active)
        ActiveCall(
          id: c.id,
          accepted: c.isAccepted,
          receivedAt: DateTime.tryParse('${c.extra?['receivedAt'] ?? ''}'),
          ring: RingPayload.fromExtra(c.id, c.extra),
        ),
    ];
    final plan = planCleanup(calls, DateTime.now(), inCallId: inCallId);
    for (final c in plan.end) {
      await endPhoneCall(c.id);
    }
    final j = plan.join;
    if (j != null) _h.onAccept(j.ring!, foreground: isForeground());
  }

  Future<void> dispose() async => _sub?.cancel();
}
