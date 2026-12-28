// 통화 소리 경로(2026-12-28 기기 시험 — 안드로이드 0.1.2에서 상대 소리가 귀에 대는 수화기로 나옴).
// 규칙(안드로이드·아이폰·아이패드 같음): 기본 스피커, 유선·블루투스 이어폰이 연결돼 있으면 이어폰, 빼면 스피커. 화면 버튼은 없다.
//  - LiveKit: AudioManager.instance.setSpeakerOutputPreferred(true) — 스피커를 고르되 이어폰이 있으면 이어폰이 먼저(force 없음). 아이폰은 videoChat 모드·스피커 기본.
//  - 안드로이드: 통화가 휴대폰 통화(텔레콤)로 등록돼 있으면 텔레콤이 경로를 정하므로, 그 통화에 직접 경로를 준다(mf/system
//    callAudioRoute — CallAudioRoute.kt). 이어폰을 꽂고 빼는 것은 안드로이드 쪽이 기기 변화마다 다시 맞춘다.
// 다시 맞추는 때: 연결된 직후, 다시 연결됨, 앱이 앞으로 옴(화면을 껐다 켬·다른 앱에 다녀옴 포함). 끝나면 callAudioStop.
import 'dart:io';

import 'package:flutter/services.dart';

class CallAudio {
  CallAudio({MethodChannel? channel, bool? android})
      : _ch = channel ?? const MethodChannel('mf/system'),
        _android = android ?? Platform.isAndroid;

  final MethodChannel _ch;
  final bool _android;

  /// 안드로이드 휴대폰 통화에 경로를 준다(아이폰·아이패드는 LiveKit 설정이 맡아 할 일 없음). 실패해도 통화는 그대로.
  Future<void> route(String? phoneCallId) async {
    if (!_android) return;
    try {
      await _ch.invokeMethod<void>('callAudioRoute', {'id': phoneCallId});
    } catch (_) {}
  }

  Future<void> stop() async {
    if (!_android) return;
    try {
      await _ch.invokeMethod<void>('callAudioStop');
    } catch (_) {}
  }
}
