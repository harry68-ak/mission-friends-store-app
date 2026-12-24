// 통화 하나(S02~S08). 입장권은 서버에서 받고(CallApi.token), LiveKit 방에 들어가 상태를 화면에 알린다.
// 스파이크 8-4에서 가져온 규칙: 소리 끔은 한 곳(applyMute)에서만 — 휴대폰 통화 화면 소리 끔과 앱 버튼이 같은 길 /
// 통화가 끝나는 모든 길(나가기·방 닫힘·연결 실패·신고)에서 휴대폰 통화 상태를 끝냄(endCall) / 연결되면 setCallConnected /
// 권한 없이 방에 들어가지 않음 / 입장권·주소는 기록에 찍지 않음(방 이름도 서버 기록에만).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:livekit_client/livekit_client.dart';

import '../app/strings.dart';
import '../incoming/ring_service.dart' show endPhoneCall;
import '../net/call_api.dart';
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
  CallController(this.ctx, this._api, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final CallContext ctx;
  final CallApi _api;
  final DateTime Function() _clock;

  Room? _room;
  EventsListener<RoomEvent>? _listener;
  Timer? _tick;
  bool _ending = false;

  CallPhase phase = CallPhase.preview;
  Txt? problem; // S07·거절 문구
  bool micMuted = false;
  bool cameraOn = false;
  bool partnerCameraOn = false;
  bool weakConnection = false;
  EndNotice endNotice = EndNotice.none;

  /// 상대와 한 번이라도 이어졌나(S08 "한 번도 이어지지 않음" 가름, 품질 평가 조건)
  bool everTogether = false;
  Duration _together = Duration.zero;
  DateTime? _togetherSince;

  /// 서버 판정으로 막혀 끝났나(통화 중 신고 — S09 "신고받은 쪽")
  bool endedByHold = false;

  int get minutes => talkMinutes(_together + (_togetherSince == null ? Duration.zero : _clock().difference(_togetherSince!)));

  Room? get room => _room;
  RemoteParticipant? get partner => _room?.remoteParticipants.values.firstOrNull;

  /// [들어가기]. camera=false면 소리로만(카메라 권한 없음·잠긴 기기에서 받음 — 미성년 학생 화면이 미리보기 없이 켜지지 않게).
  Future<void> join({required bool camera}) async {
    if (_room != null || _ending) return;
    _set(CallPhase.joining);
    unawaited(_api.event(ctx.classSessionId, CallEvent.joinAttempt));
    final t = await _api.token(ctx.classSessionId);
    switch (t) {
      case TokenOk():
        break;
      case TokenDenied(:final reason):
        endedByHold = reason == 'on_hold';
        return _fail(deniedText(reason), code: 'denied_${reason ?? 'none'}', endPhone: true);
      case TokenUnauthorized():
        return _fail(T.loginAgain, code: 'unauthorized', endPhone: true);
      case TokenFailed(:final status):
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
        _onPeople();
      })
      ..on<ParticipantConnectionQualityUpdatedEvent>((e) {
        if (e.participant is LocalParticipant) {
          weakConnection = e.connectionQuality == ConnectionQuality.poor || e.connectionQuality == ConnectionQuality.lost;
          notifyListeners();
        }
      })
      ..on<RoomDisconnectedEvent>((e) => _onDisconnected(e.reason));

    try {
      await room.connect(t.serverUrl, t.token).timeout(const Duration(seconds: 20));
      await room.localParticipant?.setMicrophoneEnabled(true);
      if (camera) await room.localParticipant?.setCameraEnabled(true);
      cameraOn = camera;
      final id = ctx.ringId;
      if (id != null) await FlutterCallkitIncoming.setCallConnected(id);
      unawaited(_api.event(ctx.classSessionId, CallEvent.joined, {'camera': camera ? 'on' : 'off', 'mic': 'on'}));
      _tick = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
      _onPeople();
    } catch (e) {
      // 오류 문구에 주소·입장권이 섞일 수 있어 종류만 남긴다.
      unawaited(_api.event(ctx.classSessionId, CallEvent.joinFailed, {'reason': e.runtimeType.toString()}));
      await _teardown();
      return _fail(T.cannotConnect, code: 'connect', endPhone: false);
    }
  }

  void _onPeople() {
    final room = _room;
    if (room == null || _ending) return;
    final p = partner;
    final now = _clock();
    if (p != null) {
      everTogether = true;
      _togetherSince ??= now;
      partnerCameraOn = p.videoTrackPublications.any((t) => t.subscribed && !t.muted);
      _set(CallPhase.inCall);
    } else {
      if (_togetherSince != null) {
        _together += now.difference(_togetherSince!);
        _togetherSince = null;
      }
      partnerCameraOn = false;
      _set(everTogether ? CallPhase.partnerLeft : CallPhase.waiting);
    }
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
    final closedByServer = reason == DisconnectReason.roomDeleted || reason == DisconnectReason.participantRemoved;
    unawaited(_api.event(ctx.classSessionId, CallEvent.left, {'disconnect': reason?.name ?? 'unknown'}));
    if (closedByServer) {
      // 신고로 닫혔는지는 응답에서 알 수 없다 — 다시 입장권을 물어 on_hold면 S09 "신고받은 쪽" 문구(서버 화면 값만 씀).
      unawaited(_endAfterServerClose());
    } else {
      unawaited(_teardown().then((_) => _fail(T.cannotConnect, code: 'disconnected', endPhone: true)));
    }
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
    final mine = ctx.ringId;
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
    final id = ctx.ringId;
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
    if (_ending) return;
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

  Future<void> _endPhoneCall() async {
    final id = ctx.ringId;
    if (id != null) await endPhoneCall(id);
  }

  Future<void> _teardown() async {
    _ending = true;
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
    await _endPhoneCall();
    cameraOn = false;
    micMuted = false;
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
