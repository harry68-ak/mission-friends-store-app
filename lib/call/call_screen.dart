// 통화 화면 S02(미리보기) · S04(혼자 기다림) · S05(통화 중) · S06(자료|메시지 칸 — 웹) · S07(연결 문제·상대가 나감) · S08(통화 뒤).
// 화면정의서 통화·메신저 v1.0 2장. 녹화·화면 공유·필터 없음(S05).
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../app/config.dart';
import '../app/coordinator.dart';
import '../app/strings.dart';
import '../app/theme.dart';
import '../net/call_api.dart';
import '../web/bridge.dart';
import '../web/web_view.dart';
import 'call_controller.dart';
import 'call_rules.dart';

class CallScreen extends StatefulWidget {
  const CallScreen({super.key, required this.controller, required this.coordinator, this.autoJoinAudioOnly = false});

  final CallController controller;
  final Coordinator coordinator;

  /// 잠긴 기기에서 울림을 받음 — 미리보기 없이 소리로만 들어간다(coordinator.dart _onRingAccept).
  final bool autoJoinAudioOnly;

  @override
  State<CallScreen> createState() => _CallScreenState();
}

enum _Panel { none, half, full }

class _CallScreenState extends State<CallScreen> with WidgetsBindingObserver {
  CallController get c => widget.controller;
  Role get role => c.ctx.role;
  String t(Txt x, [Map<String, String> v = const {}]) => (v.isEmpty ? x : x.fill(v)).forRole(role);

  PermissionStatus? _mic;
  PermissionStatus? _camera;
  LocalVideoTrack? _preview;
  WebViewController? _panelWeb;
  _Panel _panel = _Panel.none;
  RingResult? _ring;
  bool _ringing = false;

  /// 이 통화에서 내가 [부르기]로 실제로 보냈는가(rangByMeAfter — "알림을 보냈어요"는 이때만, 2026-12-30)
  bool _rangThisCall = false;
  String? _quality;

  /// [부르기] 다음 시각(서버 /api/call/ring-status — 3-4). null = 아직 모름.
  /// 🔄2026-12-27 기기 시험 A2: 모르는 동안은 흐리게 둔다(전에는 누를 수 있게 둬서, 들어온 직후 서버가 "기다리고 있어요" 알림을 보낸 뒤인데도 눌리는 것처럼 보였다).
  /// 서버에 묻지 못했으면(_ringStatusFailed) 예전처럼 누를 수 있게 — 누를 때의 판정은 서버가 한다.
  RingStatus? _ringStatus;
  bool _ringStatusFailed = false;
  bool _ringStatusLoading = false;

  /// 칸(자료·메시지) 웹 화면을 불러오지 못함(인터넷 끊김 등 — C10)
  bool _panelFailed = false;

  /// 혼자 기다리는 동안 1초마다 다시 그린다 — 시작 시각이 되면 [부르기]가 저절로 나오고 남은 시간이 줄어든다(2-2·3-4).
  /// 전에는 끝나기 안내·통화 분이 바뀔 때만 다시 그려, 혼자 기다리면 시작 시각이 지나도 "○○:○○이 되면"에 멈췄다.
  Timer? _clockTick;

  /// 통화 끝 화면의 분 — 수업 전체 합계(서버 /api/call/talk-time, 2-3). 못 받으면 앱이 센 값.
  int? _serverMinutes;
  CallPhase? _lastPhase;

  static const _system = MethodChannel('mf/system');
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    c.addListener(_onChange);
    widget.coordinator.closePanel = () => setState(() => _panel = _Panel.none);
    // 통화 화면에 있는 동안 화면이 저절로 꺼지지 않게(두 OS — 2-1). 나갈 때(dispose) 푼다.
    unawaited(_keepScreenOn(true));
    _clockTick = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted || c.phase != CallPhase.waiting) return;
      // 혼자 기다리는 동안 [부르기] 상태를 10초마다 다시 묻는다 — 들어온 직후 서버가 보낸 "기다리고 있어요" 알림이 늦게 기록돼도 남은 시간이 저절로 나오게(A2)
      if (t.tick % 10 == 3) unawaited(_loadRingStatus());
      setState(() {});
    });
    unawaited(_start());
  }

  Future<void> _keepScreenOn(bool on) async {
    try {
      await _system.invokeMethod<void>('keepScreenOn', {'on': on});
    } on MissingPluginException {
      // 통로 없음 — 그대로
    } on PlatformException {
      // 무시 — 화면 켜짐 유지는 보조 기능
    }
  }

  Future<void> _loadRingStatus() async {
    if (_ringStatusLoading) return;
    _ringStatusLoading = true;
    final s = await widget.coordinator.callApi.ringStatus(c.ctx.classSessionId);
    _ringStatusLoading = false;
    if (!mounted) return;
    setState(() {
      if (s != null) _ringStatus = s;
      _ringStatusFailed = s == null && _ringStatus == null;
    });
  }

  Future<void> _loadServerMinutes() async {
    // 방을 나간 직후에는 서버의 "나감" 기록이 1~2초 늦게 닿을 수 있어 잠깐 기다렸다 묻는다.
    await Future<void>.delayed(const Duration(seconds: 2));
    final m = await widget.coordinator.callApi.talkMinutes(c.ctx.classSessionId);
    if (mounted && m != null) setState(() => _serverMinutes = m);
  }

  Future<void> _start() async {
    if (widget.autoJoinAudioOnly) {
      final mic = await Permission.microphone.status;
      setState(() => _mic = mic);
      if (mic.isGranted) {
        _preparePanel();
        await c.join(camera: false);
      }
      return;
    }
    await _askPermissions();
  }

  /// S02 — 마이크·카메라 권한을 묻고 내 카메라 미리보기를 켠다.
  Future<void> _askPermissions() async {
    final r = await [Permission.microphone, Permission.camera].request();
    if (!mounted) return;
    setState(() {
      _mic = r[Permission.microphone];
      _camera = r[Permission.camera];
    });
    if (_camera?.isGranted ?? false) {
      try {
        final track = await LocalVideoTrack.createCameraTrack();
        if (!mounted) {
          await track.stop();
          return;
        }
        setState(() => _preview = track);
      } catch (_) {
        setState(() => _camera = PermissionStatus.denied);
      }
    }
  }

  Future<void> _stopPreview() async {
    final p = _preview;
    _preview = null;
    await p?.stop();
    await p?.dispose();
  }

  void _preparePanel() {
    final origin = AppConfig.webOrigin;
    if (origin == null || _panelWeb != null) return;
    // 방에 들어갈 때 자료를 미리 받아 둔다(S06). 같은 쿠키 저장소라 따로 로그인하지 않는다.
    _panelWeb = buildWebController(
      origin: origin,
      onMessage: widget.coordinator.onWebMessage,
      onLoadState: (failed) {
        if (mounted && failed != _panelFailed) setState(() => _panelFailed = failed);
      },
      onPageFinished: widget.coordinator.syncVisibility,
    )
      ..loadRequest(origin.resolve(panelPath(c.ctx.classSessionId, message: false)));
    widget.coordinator.panelWeb = _panelWeb; // 칸 안 대화방의 파일 열기 실패 알림(2026-12-27 C)
  }

  Future<void> _enter() async {
    final mode = enterModeOf(mic: _mic?.isGranted ?? false, camera: _camera?.isGranted ?? false);
    if (mode == EnterMode.blocked) return;
    await _stopPreview();
    _preparePanel();
    await c.join(camera: mode == EnterMode.full);
  }

  void _openPanel({String? path}) {
    final origin = AppConfig.webOrigin;
    _preparePanel();
    if (path != null && origin != null) _panelWeb?.loadRequest(origin.resolve(path));
    setState(() => _panel = _Panel.half);
  }

  Future<void> _pressRing() async {
    if (_ringing) return;
    setState(() => _ringing = true);
    final r = await widget.coordinator.callApi.ring(c.ctx.classSessionId);
    if (!mounted) return;
    setState(() {
      _ring = r;
      _rangThisCall = rangByMeAfter(_rangThisCall, r.outcome);
      _ringing = false;
    });
    // 누른 뒤 다음 시각을 다시 묻는다(불렀으면 2분 뒤, 기다려야 하면 그 시각)
    unawaited(_loadRingStatus());
  }

  void _after(AfterCallAction a) => widget.coordinator.afterCall(c.ctx.classSessionId, a);

  void _onChange() {
    final p = c.phase;
    if (p != _lastPhase) {
      _lastPhase = p;
      if (p == CallPhase.waiting) unawaited(_loadRingStatus());
      if (p == CallPhase.ended && c.everTogether) unawaited(_loadServerMinutes());
    }
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (c.room == null) return;
    if (s == AppLifecycleState.paused) {
      c.onAppPaused();
      unawaited(widget.coordinator.callApi.event(c.ctx.classSessionId, CallEvent.backgrounded));
    }
    if (s == AppLifecycleState.resumed) {
      unawaited(widget.coordinator.callApi.event(c.ctx.classSessionId, CallEvent.foregrounded));
      c.onAppResumed();
      if (c.phase == CallPhase.waiting) unawaited(_loadRingStatus());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    c.removeListener(_onChange);
    _clockTick?.cancel();
    unawaited(_keepScreenOn(false));
    widget.coordinator.closePanel = null;
    if (identical(widget.coordinator.panelWeb, _panelWeb)) widget.coordinator.panelWeb = null;
    unawaited(_stopPreview());
    super.dispose();
  }

  // ───────────────────────────── 화면

  @override
  Widget build(BuildContext context) {
    final inRoom = c.phase == CallPhase.waiting || c.phase == CallPhase.inCall || c.phase == CallPhase.partnerLeft || c.phase == CallPhase.reconnecting;
    // 통화 화면은 검은 바탕 — 맨 위 상태 표시줄(시각·배터리)을 밝은 글자로(3-1: 어두운 글자라 안 보였다)
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent),
      child: PopScope(
      // 통화 중에는 뒤로 가기로 나가지 않는다(나가기 버튼으로만) — 칸이 열려 있으면 칸만 닫는다.
      canPop: !inRoom && _panel == _Panel.none,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _panel != _Panel.none) setState(() => _panel = _Panel.none);
      },
      child: Scaffold(
        backgroundColor: Mf.callBg,
        body: SafeArea(
          child: switch (c.phase) {
            CallPhase.preview => _previewView(),
            CallPhase.joining => const Center(child: CircularProgressIndicator(color: Colors.white)),
            CallPhase.failed => _failedView(),
            CallPhase.ended => _afterView(),
            _ => _roomView(),
          },
        ),
      ),
    ),
    );
  }

  Widget _white(String s, {double size = 16, FontWeight? weight, TextAlign align = TextAlign.center}) =>
      Text(s, textAlign: align, style: TextStyle(color: Colors.white, fontSize: size, fontWeight: weight, height: 1.4));

  Widget _button(String label, VoidCallback? onTap, {bool primary = true, Color? color}) => SizedBox(
        width: double.infinity,
        child: primary
            ? FilledButton(
                onPressed: onTap,
                style: FilledButton.styleFrom(backgroundColor: color ?? Mf.accent, padding: const EdgeInsets.symmetric(vertical: 14)),
                child: Text(label, textAlign: TextAlign.center),
              )
            : OutlinedButton(
                onPressed: onTap,
                style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white54), padding: const EdgeInsets.symmetric(vertical: 14)),
                child: Text(label, textAlign: TextAlign.center),
              ),
      );

  // S02
  Widget _previewView() {
    final mode = enterModeOf(mic: _mic?.isGranted ?? false, camera: _camera?.isGranted ?? false);
    final asked = _mic != null;
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          Row(children: [
            IconButton(onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.chevron_left, color: Colors.white), tooltip: t(T.back)),
            Expanded(child: _white(c.ctx.partnerName, size: 18, weight: FontWeight.w600, align: TextAlign.left)),
          ]),
          const SizedBox(height: 12),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Container(
                color: Colors.black,
                width: double.infinity,
                child: _preview != null
                    ? VideoTrackRenderer(_preview!, fit: VideoViewFit.cover, mirrorMode: VideoViewMirrorMode.mirror)
                    : Center(child: Icon(Icons.videocam_off, color: Colors.white38, size: 48)),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon((_mic?.isGranted ?? false) ? Icons.mic : Icons.mic_off, color: Colors.white70),
            const SizedBox(width: 8),
            _white(t(T.endsAt, {'시각': clockOf(c.ctx.closesAt, role)}), size: 14),
          ]),
          const SizedBox(height: 12),
          if (asked && mode == EnterMode.blocked) ...[
            _white(t(T.micBlocked)),
            const SizedBox(height: 12),
            _button(t(T.openSettings), () => openAppSettings()),
          ] else if (asked && mode == EnterMode.audioOnly) ...[
            _white(t(T.cameraBlocked)),
            const SizedBox(height: 12),
            _button(t(T.howToAllowCamera), () => openAppSettings(), primary: false),
            const SizedBox(height: 8),
            _button(t(T.enterAnyway), _enter),
          ] else
            _button(t(T.enter), asked ? _enter : null),
        ],
      ),
    );
  }

  // S04 · S05 · S07(상대가 나감·다시 연결 중) + S06 칸
  Widget _roomView() {
    final room = c.room;
    final partner = c.partner;
    final remoteVideo = partner?.videoTrackPublications.where((p) => p.subscribed && !p.muted).map((p) => p.track).whereType<VideoTrack>().firstOrNull;
    final localVideo = room?.localParticipant?.videoTrackPublications.map((p) => p.track).whereType<VideoTrack>().firstOrNull;
    final full = _panel == _Panel.full;

    return LayoutBuilder(builder: (context, box) {
      final panelH = switch (_panel) { _Panel.none => 0.0, _Panel.half => box.maxHeight * 0.5, _Panel.full => box.maxHeight - 150 };
      return Stack(children: [
        // 큰 영상: 통화 중이면 상대, 혼자면 나
        Positioned.fill(
          bottom: panelH,
          child: c.phase == CallPhase.inCall
              ? (remoteVideo != null
                  ? VideoTrackRenderer(remoteVideo, fit: VideoViewFit.cover)
                  : Center(child: _white(t(T.partnerCameraOff))))
              : (localVideo != null && c.cameraOn
                  ? VideoTrackRenderer(localVideo, fit: VideoViewFit.cover, mirrorMode: VideoViewMirrorMode.mirror)
                  : const SizedBox()),
        ),
        // 내 영상 작게(통화 중)
        if (c.phase == CallPhase.inCall && localVideo != null && c.cameraOn && !full)
          Positioned(
            right: 12,
            top: 64,
            width: 96,
            height: 128,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: VideoTrackRenderer(localVideo, fit: VideoViewFit.cover, mirrorMode: VideoViewMirrorMode.mirror),
            ),
          ),
        Positioned(left: 0, right: 0, top: 0, child: _topBar()),
        if (!full) Positioned(left: 16, right: 16, top: 64, child: _notices()),
        if (c.phase != CallPhase.inCall && !full) Positioned(left: 16, right: 16, bottom: 96 + panelH, child: _waitingCard()),
        Positioned(left: 0, right: 0, bottom: panelH, child: _controls()),
        if (_panel != _Panel.none)
          Positioned(left: 0, right: 0, bottom: 0, height: panelH, child: _panelView()),
      ]);
    });
  }

  Widget _topBar() => Container(
        color: Colors.black45,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(children: [
          Expanded(child: _white(c.ctx.partnerName, weight: FontWeight.w600, align: TextAlign.left)),
          _white(t(T.endsAt, {'시각': clockOf(c.ctx.closesAt, role)}).split('\n').first, size: 12),
          const SizedBox(width: 8),
          TextButton(
            onPressed: () => _openPanel(path: reportPath(c.ctx.classSessionId)),
            child: Text(T.report.forRole(role).split('\n').first, style: const TextStyle(color: Colors.white)),
          ),
        ]),
      );

  Widget _notices() {
    final lines = <String>[
      if (c.phase == CallPhase.reconnecting) t(T.reconnecting),
      if (c.partnerLost && c.phase == CallPhase.inCall) t(T.partnerReconnecting, {'이름': c.ctx.partnerName}),
      if (c.weakConnection && c.phase == CallPhase.inCall) t(T.weakConnection),
      if (c.endNotice == EndNotice.fiveMin) t(T.fiveMinLeft),
      if (c.endNotice == EndNotice.oneMin) t(T.oneMinLeft),
    ];
    if (lines.isEmpty) return const SizedBox();
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(10)),
      child: _white(lines.join('\n\n'), size: 14),
    );
  }

  /// S04 안내 카드 + [부르기] / S07 상대가 나감
  Widget _waitingCard() {
    final close = clockOf(c.ctx.closesAt, role);
    final children = <Widget>[];
    final card = waitingCardOf(c.phase);
    if (card == WaitingCard.partnerLeft) {
      children
        ..add(_white(t(T.partnerLeft, {'이름': c.ctx.partnerName})))
        ..add(const SizedBox(height: 12))
        // 🔄2026-12-30 개발마스터: [기다리기]를 주 버튼으로 위에, [통화 마치기]를 보조 버튼으로 아래에(동작은 그대로).
        // 🔄2026-12-29 전에는 setState만 해 화면이 그대로였다 — 이제 혼자 기다림으로 바꿔 [부르기]가 나온다(상태가 바뀌면 _onChange가 부르기 상태를 다시 묻는다).
        ..add(_button(t(T.keepWaiting), c.keepWaiting))
        ..add(const SizedBox(height: 8))
        ..add(_button(t(T.finishCall), c.leave, primary: false));
    } else if (card == WaitingCard.alone) {
      final now = DateTime.now().toUtc();
      final started = !now.isBefore(c.ctx.startsAt);
      final r = _ring;
      final limit = r?.outcome == RingOutcome.limit || r?.remaining == 0;
      children.add(_white(t(T.waitingAlone, {'이름': c.ctx.partnerName})));
      children.add(const SizedBox(height: 12));
      if (!started) {
        children.add(_white(t(T.ringBefore, {'시각': clockOf(c.ctx.startsAt, role)}), size: 14));
      } else if (limit) {
        children.add(_white(t(T.ringLimit, {'시각': close}), size: 14));
        children.add(const SizedBox(height: 8));
        children.add(role == Role.volunteer
            ? _button(t(T.reschedule), () => _after(AfterCallAction.reschedule), primary: false)
            : _button(t(T.askHelp), () => _after(AfterCallAction.help), primary: false));
      } else {
        // 다음에 누를 수 있는 시각(서버 값). 아직 그 전이면 버튼을 흐리게 하고 이유와 남은 시간을 보인다(3-4 · 🔄A2 — 누르지 않아도).
        // 서버 값을 아직 모르면 흐리게(묻지 못했으면 예전처럼 누를 수 있게).
        final next = _ringStatus?.nextAt;
        final wait = next == null ? Duration.zero : next.difference(now);
        final unknown = _ringStatus == null && !_ringStatusFailed;
        final waiting = wait > Duration.zero || unknown;
        if (wait > Duration.zero) {
          for (final line in ringWaitLines(rangThisCall: _rangThisCall, left: _leftText(wait))) {
            children.add(_white(t(line), size: 14));
          }
        } else if (r != null) {
          children.add(_white(t(_ringNote(r.outcome)), size: 14));
        }
        children.add(const SizedBox(height: 8));
        // 남은 횟수는 서버가 알려 준 값만 보인다(B6 3번을 앱에 따로 두지 않음 — CLAUDE.md 6항). 처음 누르기 전에는 숫자 없이.
        final remaining = _ringStatus?.remaining ?? r?.remaining;
        final label = remaining == null ? t(T.ring).split(' · ').first : t(T.ring, {'n': '$remaining'});
        children.add(_button(label.split('\n').first, _ringing || waiting ? null : _pressRing));
      }
      children.add(const SizedBox(height: 8));
      children.add(_button(t(T.missionView).split('\n').first, () => _openPanel(), primary: false));
    }
    if (children.isEmpty) return const SizedBox();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
      child: Column(mainAxisSize: MainAxisSize.min, children: children),
    );
  }

  Txt _ringNote(RingOutcome o) => switch (o) {
        RingOutcome.rung => T.ringSent,
        RingOutcome.wait => T.ringWait,
        RingOutcome.calleeHere => T.partnerHere.fill({'이름': c.ctx.partnerName}),
        // 지금은 부를 수 없을 때 이유를 알 수 있게(3-4). 상대의 사정은 서버가 내보내지 않는다(unavailable 하나로 묶임).
        RingOutcome.notInRoom => T.ringNotInRoom,
        RingOutcome.notYet => T.ringBefore.fill({'시각': clockOf(c.ctx.startsAt, role)}),
        RingOutcome.failed => T.ringFailed,
        RingOutcome.limit => T.ringLimit.fill({'시각': clockOf(c.ctx.closesAt, role)}),
        RingOutcome.unavailable => T.ringUnavailableWhy,
      };

  /// "1분 20초"·"40초" — 학생 태국어 줄은 นาที·วินาที
  String _leftText(Duration d) {
    final s = (d.inMilliseconds / 1000).ceil();
    final m = s ~/ 60, r = s % 60;
    if (role == Role.student) return m > 0 ? (r > 0 ? '$m นาที $r วินาที' : '$m นาที') : '$r วินาที';
    return m > 0 ? (r > 0 ? '$m분 $r초' : '$m분') : '$r초';
  }

  Widget _controls() => Container(
        color: Colors.black45,
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          _round(c.micMuted ? Icons.mic_off : Icons.mic, t(c.micMuted ? T.unmute : T.mute), c.toggleMute),
          _round(c.cameraOn ? Icons.videocam : Icons.videocam_off, t(c.cameraOn ? T.cameraOff : T.cameraOn), c.toggleCamera),
          _round(Icons.menu_book, t(T.missionView), () => _panel == _Panel.none ? _openPanel() : setState(() => _panel = _Panel.none)),
          _round(Icons.call_end, t(T.leave), c.leave, color: Mf.danger),
        ]),
      );

  Widget _round(IconData icon, String label, VoidCallback onTap, {Color color = Colors.white24}) => Semantics(
        button: true,
        label: label,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: CircleAvatar(radius: 26, backgroundColor: color, child: Icon(icon, color: Colors.white)),
        ),
      );

  /// S06 — 아래에서 올라오는 칸(반·전체). 탭 [자료|메시지]·새 메시지 점은 웹 화면이 그린다(docs/WEB_APP_BRIDGE.md 3장).
  Widget _panelView() => Container(
        decoration: const BoxDecoration(color: Mf.paper, borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
        child: Column(children: [
          GestureDetector(
            onTap: () => setState(() => _panel = _panel == _Panel.half ? _Panel.full : _Panel.half),
            onVerticalDragEnd: (d) => setState(() {
              final v = d.primaryVelocity ?? 0;
              if (v < 0) _panel = _Panel.full;
              if (v > 0) _panel = _panel == _Panel.full ? _Panel.half : _Panel.none;
            }),
            child: Container(
              height: 28,
              alignment: Alignment.center,
              child: Container(width: 40, height: 4, decoration: BoxDecoration(color: Mf.line, borderRadius: BorderRadius.circular(2))),
            ),
          ),
          Expanded(
            child: _panelWeb == null
                ? Center(child: Text(T.noServer.ko))
                : Stack(children: [
                    WebViewWidget(controller: _panelWeb!),
                    // 🔄C10: 칸을 불러오지 못하면(인터넷 끊김) 휴대폰 기본 오류 화면(영어) 대신 안내와 [다시 시도]
                    if (_panelFailed)
                      Positioned.fill(
                        child: ColoredBox(
                          color: Mf.paper,
                          child: Center(
                            child: Column(mainAxisSize: MainAxisSize.min, children: [
                              Text(t(T.loadFailed), textAlign: TextAlign.center, style: const TextStyle(color: Mf.ink)),
                              const SizedBox(height: 12),
                              FilledButton(onPressed: () => _panelWeb?.reload(), child: Text(t(T.retry), textAlign: TextAlign.center)),
                            ]),
                          ),
                        ),
                      ),
                  ]),
          ),
        ]),
      );

  // S07 — 들어가지 못함·다시 잇지 못함
  Widget _failedView() {
    final start = c.ctx.startsAt;
    final studentCanSayCantMake = role == Role.student && DateTime.now().toUtc().isBefore(start.add(const Duration(minutes: 30)));
    final isConnectionProblem = c.problem == T.cannotConnect;
    return ListView(padding: const EdgeInsets.all(24), children: [
      const SizedBox(height: 40),
      _white(t(c.problem ?? T.cannotConnect), size: 20, weight: FontWeight.w600),
      const SizedBox(height: 16),
      if (isConnectionProblem) ...[
        _white(t(T.tryThese), size: 14, align: TextAlign.left),
        const SizedBox(height: 20),
        _button(t(T.retry), () => c.retry(camera: _camera?.isGranted ?? false)),
        const SizedBox(height: 8),
        if (role == Role.volunteer) _button(t(T.reschedule), () => _after(AfterCallAction.reschedule), primary: false),
        if (studentCanSayCantMake) _button(t(T.cantMake), () => _after(AfterCallAction.cantMake), primary: false),
        const SizedBox(height: 8),
        _button(t(T.askHelp), () => _after(AfterCallAction.help), primary: false),
      ] else
        _button(t(T.home), () => _after(AfterCallAction.home)),
    ]);
  }

  // S08 — 통화 뒤
  Widget _afterView() {
    // 수업 전체 합계(서버) — 방이 다시 열려 두 번 들어간 수업도 합(2-3). 받기 전·못 받으면 앱이 센 값.
    final minutes = _serverMinutes ?? c.minutes;
    final n = '$minutes';
    final teacher = role == Role.volunteer;
    final children = <Widget>[const SizedBox(height: 40)];
    if (c.endedByHold) {
      children
        ..add(_white(t(T.blockedEnded), size: 16))
        ..add(const SizedBox(height: 24))
        ..add(_button(t(T.home), () => _after(AfterCallAction.home)));
    } else if (!c.everTogether) {
      children
        ..add(_white(t(T.neverConnected), size: 20, weight: FontWeight.w600))
        ..add(const SizedBox(height: 24))
        ..add(_button(t(T.helpCantCall), () => _after(AfterCallAction.help)))
        ..add(const SizedBox(height: 8));
      if (teacher) {
        children
          ..add(_button(t(T.reschedule), () => _after(AfterCallAction.reschedule), primary: false))
          ..add(const SizedBox(height: 8))
          ..add(_button(t(T.writeRecord), () => _after(AfterCallAction.record), primary: false));
      } else {
        children.add(_button(t(T.home), () => _after(AfterCallAction.home), primary: false));
      }
    } else {
      children
        ..add(_white(t(T.callEnded, {'n': n}), size: 20, weight: FontWeight.w600))
        ..add(const SizedBox(height: 20))
        // 품질 평가: 둘이 이어진 적이 있을 때만, 선택(S08). 서버 저장(B15)은 아직 — docs/APP_PLAN.md 6장.
        ..add(_white(t(T.quality), size: 14))
        ..add(const SizedBox(height: 8))
        ..add(Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (final q in [('good', T.good), ('okay', T.okay), ('bad', T.bad)])
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              // 학생은 한·태 두 줄(3-6)
              // 🔄A4: 칩은 글자를 한 줄로 자른다(Flutter RawChip의 maxLines 1) — 두 줄을 직접 허용해야 태국어 줄이 보인다
              child: ChoiceChip(label: Text(t(q.$2), textAlign: TextAlign.center, maxLines: 2, softWrap: true), selected: _quality == q.$1, onSelected: (_) => setState(() => _quality = q.$1)),
            ),
        ]))
        ..add(const SizedBox(height: 20));
      if (teacher) {
        children
          // 정책 B10: 10분 이상일 때만 수업 기록에 미리 채운다 — 10분 미만이면 "미리 들어가 있어요"라고 말하지 않는다(2-3)
          ..add(_white(minutes >= 10 ? t(T.recordPrefilled, {'n': n}) : t(T.recordWrite), size: 14))
          ..add(const SizedBox(height: 12))
          ..add(_button(t(T.writeRecord), () => _after(AfterCallAction.record)))
          ..add(const SizedBox(height: 8))
          ..add(_button(t(T.later), () => _after(AfterCallAction.home), primary: false));
      } else {
        children
          ..add(_button(t(T.leaveWord), () => _after(AfterCallAction.word)))
          ..add(const SizedBox(height: 8))
          ..add(_button(t(T.home), () => _after(AfterCallAction.home), primary: false));
      }
      children
        ..add(const SizedBox(height: 24))
        ..add(TextButton(
          onPressed: () => _after(AfterCallAction.report),
          // 학생은 한·태(3-6) — "불편한 일이 있었나요? [신고]" / 태국어 줄
          child: Text(
            role == Role.student
                ? '${T.anythingWrong.ko} [${T.report.ko}]\n${T.anythingWrong.th} [${T.report.th}]'
                : '${T.anythingWrong.ko} [${T.report.ko}]',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70),
          ),
        ));
    }
    return ListView(padding: const EdgeInsets.all(24), children: children);
  }
}
