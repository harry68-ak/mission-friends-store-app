// 통화 하나(S02~S08). 입장권은 서버에서 받고(CallApi.token), LiveKit 방에 들어가 상태를 화면에 알린다.
// 스파이크 8-4에서 가져온 규칙: 소리 끔은 한 곳(applyMute)에서만 — 휴대폰 통화 화면 소리 끔과 앱 버튼이 같은 길 /
// 통화가 끝나는 모든 길(나가기·방 닫힘·연결 실패·신고)에서 휴대폰 통화 상태를 끝냄(endCall) / 연결되면 setCallConnected /
// 권한 없이 방에 들어가지 않음 / 입장권·주소는 기록에 찍지 않음(방 이름도 서버 기록에만).
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart' show AndroidParams, CallKitParams, IOSParams, NotificationParams;
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:livekit_client/livekit_client.dart';

import '../app/strings.dart';
import '../incoming/ring_service.dart' show endPhoneCall;
import '../net/call_api.dart';
import 'call_audio.dart';
import 'call_rules.dart';

class CallContext {
  const CallContext({
    required this.classSessionId,
    required this.partnerName,
    required this.role,
    required this.startsAt,
    required this.closesAt,
    this.ringId,
  });

  final String classSessionId;
  final String partnerName;
  final Role role;
  final DateTime startsAt;
  final DateTime closesAt;

  /// 울림으로 시작했으면 휴대폰 통화 id(울림 패키지). 웹 [수업 입장]으로 시작했으면 null.
  final String? ringId;
}

class CallController extends ChangeNotifier {
  CallController(this.ctx, this._api, {DateTime Function()? clock, CallAudio? audio})
      : _clock = clock ?? DateTime.now,
        _audio = audio ?? CallAudio(),
        _phoneId = ctx.ringId;

  final CallContext ctx;
  final CallApi _api;
  final DateTime Function() _clock;
  final CallAudio _audio;

  Room? _room;
  EventsListener<RoomEvent>? _listener;
  Timer? _tick;
  bool _ending = false;

  /// 휴대폰에 등록된 통화 id — 울림으로 시작했으면 ringId, 안드로이드에서 [수업 입장]으로 시작했으면 앱이 등록한 id(startCall).
  /// 안드로이드는 휴대폰 통화로 등록돼야 포그라운드 서비스(통화·마이크·카메라)가 돌아, 화면을 끄거나 다른 앱을 봐도 소리가 유지된다
  /// (2026-12-26 기기 시험 2-1: 웹 입장 통화는 등록이 없어 뒤로 가면 25~50초 뒤 끊김 — 스파이크 통과는 [받기] 길이었다).
  String? _phoneId;
  String? get phoneCallId => _phoneId;

  /// 저절로 다시 들어가는 중(연결이 끊김 — 2-1). 이 동안은 S07 실패 화면 대신 "다시 연결하는 중"을 보인다.
  bool _rejoining = false;
  DateTime? _pausedAt;

  /// 🔄2027-01-01: 입장은 한 번에 하나 — 도는 중인 입장(있으면 같은 것을 돌려준다). [나가기]·다시 시도·다시 들어가기(_teardown)가 비운다.
  Future<void>? _joinFuture;

  /// 🔄2027-01-01: _teardown마다 1씩 오른다. 입장권·연결을 기다리는 사이 이 값이 바뀌었으면 그 입장은 버린다
  /// (나간 방에 늦게 들어가거나, 늦게 실패한 입장이 지금 방을 닫지 않게).
  int _epoch = 0;

  /// 상대 연결이 끊겨 영상이 멈춤(상대 쪽 연결 품질 "끊김")
  bool partnerLost = false;

  CallPhase phase = CallPhase.preview;
  Txt? problem; // S07·거절 문구
  bool micMuted = false;
  bool cameraOn = false;
  bool partnerCameraOn = false;
  bool weakConnection = false;
  EndNotice endNotice = EndNotice.none;

  /// 상대와 한 번이라도 이어졌나(S08 "한 번도 이어지지 않음" 가름, 품질 평가 조건)
  bool everTogether = false;

  /// 상대가 나간 뒤 [기다리기]를 골랐는지 — 상대가 다시 들어오면 지운다(alonePhase, 2026-12-29).
  bool keptWaiting = false;
  Duration _together = Duration.zero;
  DateTime? _togetherSince;

  /// 서버 판정으로 막혀 끝났나(통화 중 신고 — S09 "신고받은 쪽")
  bool endedByHold = false;

  int get minutes => talkMinutes(_together + (_togetherSince == null ? Duration.zero : _clock().difference(_togetherSince!)));

  Room? get room => _room;
  RemoteParticipant? get partner => _room?.remoteParticipants.values.firstOrNull;

  /// [들어가기]. camera=false면 소리로만(카메라 권한 없음·잠긴 기기에서 받음 — 미성년 학생 화면이 미리보기 없이 켜지지 않게).
  Future<void> join({required bool camera}) {
    final running = _joinFuture;
    if (running != null) return running; // 이미 들어가는 중 — 두 번째 입장을 만들지 않는다
    if (_room != null || _ending) return Future<void>.value();
    late final Future<void> f;
    f = _joinOnce(camera: camera).whenComplete(() {
      if (identical(_joinFuture, f)) _joinFuture = null;
    });
    _joinFuture = f;
    return f;
  }

  /// 입장이 도는 중인지(화면·시험용).
  bool get joining => _joinFuture != null;

  Future<void> _joinOnce({required bool camera}) async {
    final epoch = _epoch;
    if (!_rejoining) _set(CallPhase.joining);
    unawaited(_api.event(ctx.classSessionId, CallEvent.joinAttempt));
    final t = await _api.token(ctx.classSessionId);
    if (epoch != _epoch) return; // 입장권을 받는 사이 [나가기]·다시 시도 — 이 입장은 버린다
    switch (t) {
      case TokenOk():
        break;
      case TokenDenied(:final reason):
        endedByHold = reason == 'on_hold';
        _rejoining = false;
        return _fail(deniedText(reason), code: 'denied_${reason ?? 'none'}', endPhone: true);
      case TokenUnauthorized():
        _rejoining = false;
        return _fail(T.loginAgain, code: 'unauthorized', endPhone: true);
      case TokenFailed(:final status):
        if (_rejoining) throw const _RejoinFailed();
        return _fail(T.cannotConnect, code: status == 0 ? 'network' : 'server_$status', endPhone: false);
    }

    final room = Room(roomOptions: const RoomOptions(adaptiveStream: true, dynacast: true));
    _room = room;
    _listener = room.createListener()
      ..on<ParticipantConnectedEvent>((_) => _onPeople())
      ..on<ParticipantDisconnectedEvent>((_) => _onPeople())
      ..on<TrackSubscribedEvent>((_) => _onPeople())
      ..on<TrackUnsubscribedEvent>((_) => _onPeople())
      ..on<TrackMutedEvent>((_) => _onPeople())
      ..on<TrackUnmutedEvent>((_) => _onPeople())
      ..on<RoomReconnectingEvent>((_) {
        unawaited(_api.event(ctx.classSessionId, CallEvent.reconnecting));
        _set(CallPhase.reconnecting);
      })
      ..on<RoomReconnectedEvent>((_) {
        unawaited(_api.event(ctx.classSessionId, CallEvent.reconnected));
        unawaited(applyAudioRoute());
        _onPeople();
      })
      ..on<ParticipantConnectionQualityUpdatedEvent>((e) {
        if (e.participant is LocalParticipant) {
          weakConnection = e.connectionQuality == ConnectionQuality.poor || e.connectionQuality == ConnectionQuality.lost;
          notifyListeners();
        } else {
          partnerLost = e.connectionQuality == ConnectionQuality.lost;
          notifyListeners();
        }
      })
      ..on<RoomDisconnectedEvent>((e) {
        if (identical(_room, room)) _onDisconnected(e.reason); // 지난 방의 끊김은 지금 통화와 상관없다
      });

    try {
      await room.connect(t.serverUrl, t.token).timeout(const Duration(seconds: 20));
      if (epoch != _epoch) return await _closeStale(room); // 연결하는 사이 [나가기]·다시 들어가기
      await room.localParticipant?.setMicrophoneEnabled(true);
      if (camera) await room.localParticipant?.setCameraEnabled(true);
      cameraOn = camera;
      await _registerPhoneCall();
      final id = _phoneId;
      if (id != null) await FlutterCallkitIncoming.setCallConnected(id);
      await applyAudioRoute();
      _rejoining = false;
      unawaited(_api.event(ctx.classSessionId, CallEvent.joined, {'camera': camera ? 'on' : 'off', 'mic': 'on'}));
      _tick = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
      _onPeople();
    } catch (e) {
      // 그사이 나갔거나 새 입장이 시작됐으면 이 방만 닫고 지금 통화(새 방)는 건드리지 않는다.
      if (epoch != _epoch) return await _closeStale(room);
      // 오류 문구에 주소·입장권이 섞일 수 있어 종류만 남긴다.
      unawaited(_api.event(ctx.classSessionId, CallEvent.joinFailed, {'reason': e.runtimeType.toString()}));
      await _teardown(endPhone: !_rejoining);
      if (_rejoining) {
        _ending = false;
        throw const _RejoinFailed();
      }
      return _fail(T.cannotConnect, code: 'connect', endPhone: false);
    }
  }

  Future<void> _closeStale(Room room) async {
    if (identical(_room, room)) return;
    try {
      await room.disconnect();
      await room.dispose();
    } catch (_) {}
  }

  /// 안드로이드 [수업 입장] 통화를 휴대폰 통화로 등록한다(포그라운드 서비스 + 알림줄 "통화 중" — 패키지 startCall, 3.1.6 원본 확인:
  /// ACTION_CALL_START → 텔레콤 발신 통화 등록 + 통화·마이크·카메라 종류의 포그라운드 서비스). 이미 있으면(울림·다시 들어감) 그대로.
  /// 실패해도 통화는 막지 않는다(화면이 앞에 있는 동안은 그대로 된다). 아이폰·아이패드는 지금 그대로(뒤로 가도 소리 유지 — 기기 시험 통과).
  Future<void> _registerPhoneCall() async {
    if (_phoneId != null || !Platform.isAndroid) return;
    final id = uuidV4();
    try {
      await FlutterCallkitIncoming.startCall(CallKitParams(
        id: id,
        nameCaller: ctx.partnerName,
        appName: T.appName,
        handle: T.inCallHandle,
        type: 0,
        extra: const {'kind': 'web_entry'},
        callingNotification: NotificationParams(showNotification: true, subtitle: T.inCallHandle, callbackText: T.leave.ko),
        android: const AndroidParams(isCustomNotification: false, isShowCallID: false, incomingCallNotificationChannelName: '수업 통화 울림'),
        ios: const IOSParams(normalHandle: 1, includesCallsInRecents: false, audioSessionMode: 'videoChat'),
      ));
      _phoneId = id;
    } catch (_) {
      // 등록 실패 — 종류만 기록하고 통화는 그대로
      unawaited(_api.event(ctx.classSessionId, CallEvent.joinFailed, {'reason': 'phone_register'}));
    }
  }

  void _onPeople() {
    final room = _room;
    if (room == null || _ending) return;
    final p = partner;
    final now = _clock();
    if (p != null) {
      everTogether = true;
      keptWaiting = false;
      _togetherSince ??= now;
      partnerCameraOn = p.videoTrackPublications.any((t) => t.subscribed && !t.muted);
      _set(CallPhase.inCall);
    } else {
      if (_togetherSince != null) {
        _together += now.difference(_togetherSince!);
        _togetherSince = null;
      }
      partnerCameraOn = false;
      _set(alonePhase(everTogether: everTogether, keptWaiting: keptWaiting));
    }
  }

  /// S07 "나갔어요" 카드의 [기다리기] — 카드를 닫고 혼자 기다리는 화면(S04, [부르기] 포함)으로. 부르기 규칙(간격·횟수·시간)은 서버가 그대로 정한다.
  void keepWaiting() {
    keptWaiting = true;
    if (phase == CallPhase.partnerLeft) _set(alonePhase(everTogether: everTogether, keptWaiting: keptWaiting));
  }

  void _onTick() {
    final now = _clock();
    final n = endNoticeAt(now, ctx.closesAt);
    if (n != endNotice) {
      endNotice = n;
      notifyListeners();
    }
    if (minutes != _lastMinutes) {
      _lastMinutes = minutes;
      notifyListeners();
    }
  }

  int _lastMinutes = 0;

  /// 방이 끊김: 서버가 방을 닫음(시간이 됨·신고) → S08, 그 밖(연결이 끊겨 다시 잇지 못함) → S07 "연결이 안 돼요".
  void _onDisconnected(DisconnectReason? reason) {
    if (_ending) return;
    unawaited(_api.event(ctx.classSessionId, CallEvent.left, {'disconnect': reason?.name ?? 'unknown'}));
    switch (disconnectActionOf(reason?.name)) {
      case DisconnectAction.serverClosed:
        // 신고로 닫혔는지는 응답에서 알 수 없다 — 다시 입장권을 물어 on_hold면 S09 "신고받은 쪽" 문구(서버 화면 값만 씀).
        unawaited(_endAfterServerClose());
      case DisconnectAction.replaced:
        unawaited(_endReplaced());
      case DisconnectAction.rejoin:
        unawaited(_autoRejoin());
    }
  }

  /// 같은 계정이 다른 곳(다른 기기·웹)에서 들어와 밀려남 — 다시 들어가지 않고 S07 "연결이 안 돼요"([다시 시도]는 사람이).
  Future<void> _endReplaced() async {
    _rejoining = false;
    await _teardown();
    _fail(T.cannotConnect, code: 'duplicate_identity', endPhone: false);
  }

  /// 연결이 끊김 → "다시 연결하는 중"을 보이며 저절로 다시 들어간다(2-1). 휴대폰 통화 등록은 그대로 둔다(뒤에 있을 때 새로 등록할 수 없음).
  /// 방이 닫힐 시각 전까지 3번(2·5·10초 뒤) 해 보고, 안 되면 S07 "연결이 안 돼요".
  Future<void> _autoRejoin() async {
    if (_rejoining || _joinFuture != null) return; // 들어가는 중이면 그 입장이 끝을 정한다
    _rejoining = true;
    _set(CallPhase.reconnecting);
    unawaited(_api.event(ctx.classSessionId, CallEvent.reconnecting, {'reason': 'auto_rejoin'}));
    final camera = cameraOn;
    await _teardown(endPhone: false);
    _ending = false;
    for (final wait in const [Duration(seconds: 2), Duration(seconds: 5), Duration(seconds: 10)]) {
      await Future<void>.delayed(wait);
      if (!_rejoining || _ending) return; // 그사이 [나가기]
      if (!_clock().toUtc().isBefore(ctx.closesAt)) break;
      try {
        await join(camera: camera);
        if (_room != null) {
          unawaited(_api.event(ctx.classSessionId, CallEvent.reconnected, {'reason': 'auto_rejoin'}));
          return;
        }
        if (!_rejoining) return; // 거절(신고·시간 지남 등)로 이미 화면이 바뀜
      } on _RejoinFailed {
        // 다음 회차
      }
    }
    _rejoining = false;
    _fail(T.cannotConnect, code: 'disconnected', endPhone: true);
  }

  /// 앱이 뒤로 감·다시 앞으로(통화 화면이 알림). 앞으로 왔을 때 연결이 살아 있지 않으면 기다리지 않고 바로 다시 들어간다 —
  /// 기기 시험에서 돌아온 뒤 LiveKit이 스스로 다시 잇기까지 최대 74초 동안 멈춘 화면만 보였다.
  void onAppPaused() => _pausedAt = _clock();

  void onAppResumed() {
    final room = _room;
    final paused = _pausedAt;
    _pausedAt = null;
    if (room == null || _ending || _rejoining || joining) return; // 들어가는 중("연결 중")은 끊김이 아니다(2027-01-01)
    unawaited(applyAudioRoute());
    final away = paused == null ? Duration.zero : _clock().difference(paused);
    // 안드로이드에서 휴대폰 통화 등록이 없는 채로 오래 뒤에 있었으면(등록 실패) 서버가 이미 내보냈을 수 있다 — 다시 들어간다.
    final likelyDropped = Platform.isAndroid && _phoneId == null && away > const Duration(seconds: 20);
    final go = rejoinOnResume(
      hasRoom: true,
      joining: joining,
      rejoining: _rejoining,
      ending: _ending,
      connected: room.connectionState == ConnectionState.connected,
      likelyDropped: likelyDropped,
    );
    if (go) unawaited(_autoRejoin());
  }

  Future<void> _endAfterServerClose() async {
    await _teardown();
    final t = await _api.token(ctx.classSessionId);
    endedByHold = t is TokenDenied && t.reason == 'on_hold';
    _set(CallPhase.ended);
  }

  /// 소리 끔은 이 한 곳으로(스파이크 8-4 "소리 끔 한 곳 처리"). 휴대폰 통화 화면 사건은 callId를 넘겨 다른 통화의 사건을 거른다.
  Future<void> applyMute(bool muted, {String? callId}) async {
    final room = _room;
    if (room == null) return;
    final mine = _phoneId;
    if (callId != null && mine != null && callId.toLowerCase() != mine.toLowerCase()) return;
    if (micMuted == muted) return;
    try {
      await room.localParticipant?.setMicrophoneEnabled(!muted);
      micMuted = muted;
    } catch (_) {
      // 바꾸지 못했으면 표시도 그대로 둔다.
    }
    notifyListeners();
  }

  /// 앱 [음소거] 버튼 — 마이크를 바로 바꾸고 휴대폰 통화 화면 표시도 맞춘다(돌아오는 사건은 같은 값이라 무시됨).
  Future<void> toggleMute() async {
    final want = !micMuted;
    await applyMute(want);
    final id = _phoneId;
    if (id != null && micMuted == want) await FlutterCallkitIncoming.muteCall(id, isMuted: want);
  }

  Future<void> toggleCamera() async {
    final room = _room;
    if (room == null) return;
    final want = !cameraOn;
    try {
      await room.localParticipant?.setCameraEnabled(want);
      cameraOn = want;
    } catch (_) {}
    notifyListeners();
  }

  /// [나가기] = 나만 나감(B7). 방이 닫히기 전이면 다시 들어올 수 있다(B3 — S07).
  Future<void> leave() async {
    _rejoining = false;
    if (_ending && _room == null && phase != CallPhase.reconnecting) return;
    unawaited(_api.event(ctx.classSessionId, CallEvent.left, {'reason': 'leave_button'}));
    await _teardown();
    _set(CallPhase.ended);
  }

  /// 통화 중 신고 접수(S09 — 웹 화면이 알림) — 서버가 방을 닫지만 기다리지 않고 바로 끝낸다.
  Future<void> endAfterReport() async {
    if (_ending) return;
    await _teardown();
    _set(CallPhase.ended);
  }

  /// [다시 시도]·[다시 들어가기] — 같은 수업에 다시 들어간다(새 입장권).
  Future<void> retry({required bool camera}) async {
    await _teardown();
    _ending = false;
    problem = null;
    await join(camera: camera);
  }

  void _fail(Txt text, {required String code, required bool endPhone}) {
    problem = text;
    if (endPhone) unawaited(_endPhoneCall());
    _set(CallPhase.failed);
  }

  /// 통화 소리: 기본 스피커, 이어폰이 있으면 이어폰(2026-12-28 — call_audio.dart). 연결 직후·다시 연결·앱이 앞으로 올 때.
  Future<void> applyAudioRoute() async {
    final room = _room;
    if (room == null || _ending) return;
    try {
      await AudioManager.instance.setSpeakerOutputPreferred(true); // 스피커, 이어폰이 있으면 이어폰(force 없음)
    } catch (_) {}
    await _audio.route(_phoneId);
  }

  Future<void> _endPhoneCall() async {
    final id = _phoneId;
    if (id == null) return;
    // 앱이 등록한 통화(웹 입장)는 끝내면 id를 비운다 — 다시 들어가면 새로 등록한다. 울림 통화 id는 그대로(같은 통화).
    if (id != ctx.ringId) _phoneId = null;
    await endPhoneCall(id);
  }

  Future<void> _teardown({bool endPhone = true}) async {
    _ending = true;
    _epoch++; // 도는 입장이 있으면 버린다
    _joinFuture = null;
    _tick?.cancel();
    _tick = null;
    if (_togetherSince != null) {
      _together += _clock().difference(_togetherSince!);
      _togetherSince = null;
    }
    final room = _room;
    _room = null;
    await _listener?.dispose();
    _listener = null;
    if (room != null) {
      try {
        await room.disconnect();
        await room.dispose();
      } catch (_) {}
    }
    if (endPhone) {
      await _audio.stop();
      await _endPhoneCall();
    }
    partnerLost = false;
    if (endPhone) {
      cameraOn = false;
      micMuted = false;
    }
  }

  void _set(CallPhase p) {
    phase = p;
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(_teardown());
    super.dispose();
  }
}

/// 다시 들어가기 한 번이 실패함(다음 회차로) — 밖으로 나가지 않는다.
class _RejoinFailed implements Exception {
  const _RejoinFailed();
}
