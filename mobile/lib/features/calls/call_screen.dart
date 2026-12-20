import 'dart:async';
import 'dart:typed_data';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/inbox.dart';
import '../../core/networking/api_exception.dart';
import '../../core/realtime/live_updates.dart';
import '../../core/auth/auth_state.dart';
import '../../core/ui/fliq_theme.dart';
import '../feed/format.dart';
import '../voice/call_translate_ui.dart';
import '../voice/call_translator.dart';
import '../voice/voice_player.dart';

/// The sound and pictures of a call. The real one uses Agora; tests use a
/// fake through `Provider<CallEngine Function()>`.
abstract class CallEngine {
  /// Joins the call; false if the microphone (or camera) isn't allowed.
  Future<bool> join(CallPass pass, {required bool video});
  Future<void> renew(String token);
  Future<void> setMuted(bool muted);
  Future<void> setSpeaker(bool on);
  Future<void> setCamera(bool on);
  Future<void> switchCamera();
  Future<void> leave();

  /// FLIQ VOICE BRIDGE: hands this phone's own microphone sound (16 kHz mono
  /// 16-bit PCM) to [onPcm] while the call goes on; null stops it.
  Future<void> listenToMic(void Function(Uint8List pcm)? onPcm);

  /// Turns the other person's voice down while their translation plays.
  Future<void> duckOther(bool duck);

  /// The other person joined (true) or left (false).
  Stream<bool> get remote;
  Widget? localView();
  Widget? remoteView();
}

CallEngine callEngineOf(BuildContext context) {
  try {
    return Provider.of<CallEngine Function()>(context, listen: false)();
  } on ProviderNotFoundException {
    return AgoraCallEngine();
  }
}

class AgoraCallEngine implements CallEngine {
  RtcEngine? _engine;
  CallPass? _pass;
  int? _remoteUid;
  final _remote = StreamController<bool>.broadcast();
  AudioFrameObserver? _mic;

  @override
  Stream<bool> get remote => _remote.stream;

  @override
  Future<bool> join(CallPass pass, {required bool video}) async {
    final wanted = [Permission.microphone, if (video) Permission.camera];
    final granted = await wanted.request();
    if (!granted.values.every((s) => s.isGranted)) return false;

    final engine = createAgoraRtcEngine();
    await engine.initialize(
      RtcEngineContext(
        appId: pass.appId,
        channelProfile: ChannelProfileType.channelProfileCommunication,
      ),
    );
    engine.registerEventHandler(
      RtcEngineEventHandler(
        onUserJoined: (_, uid, _) {
          _remoteUid = uid;
          _remote.add(true);
        },
        onUserOffline: (_, uid, _) {
          if (uid == _remoteUid) _remote.add(false);
        },
        onError: (err, msg) => debugPrint('Agora call error $err $msg'),
      ),
    );
    if (video) {
      await engine.enableVideo();
      await engine.startPreview();
    } else {
      await engine.disableVideo();
    }
    await engine.setDefaultAudioRouteToSpeakerphone(video);
    await engine.joinChannel(
      token: pass.token,
      channelId: pass.channel,
      uid: pass.uid,
      options: ChannelMediaOptions(
        channelProfile: ChannelProfileType.channelProfileCommunication,
        clientRoleType: ClientRoleType.clientRoleBroadcaster,
        publishMicrophoneTrack: true,
        publishCameraTrack: video,
      ),
    );
    _engine = engine;
    _pass = pass;
    return true;
  }

  @override
  Future<void> renew(String token) async => _engine?.renewToken(token);

  @override
  Future<void> setMuted(bool muted) async =>
      _engine?.muteLocalAudioStream(muted);

  @override
  Future<void> setSpeaker(bool on) async => _engine?.setEnableSpeakerphone(on);

  @override
  Future<void> setCamera(bool on) async {
    await _engine?.muteLocalVideoStream(!on);
    if (on) {
      await _engine?.startPreview();
    } else {
      await _engine?.stopPreview();
    }
  }

  @override
  Future<void> switchCamera() async => _engine?.switchCamera();

  @override
  Future<void> listenToMic(void Function(Uint8List pcm)? onPcm) async {
    final e = _engine;
    if (e == null) return;
    final old = _mic;
    if (old != null) {
      e.getMediaEngine().unregisterAudioFrameObserver(old);
      _mic = null;
    }
    if (onPcm == null) return;
    await e.setRecordingAudioFrameParameters(
      sampleRate: 16000,
      channel: 1,
      mode: RawAudioFrameOpModeType.rawAudioFrameOpModeReadOnly,
      samplesPerCall: 1600,
    );
    final mic = AudioFrameObserver(
      onRecordAudioFrame: (_, frame) {
        final b = frame.buffer;
        if (b != null) onPcm(b);
      },
    );
    e.getMediaEngine().registerAudioFrameObserver(mic);
    _mic = mic;
  }

  @override
  Future<void> duckOther(bool duck) async {
    final uid = _remoteUid;
    if (uid == null) return;
    await _engine?.adjustUserPlaybackSignalVolume(
      uid: uid,
      volume: duck ? 15 : 100,
    );
  }

  @override
  Future<void> leave() async {
    final e = _engine;
    _engine = null;
    final mic = _mic;
    if (e != null && mic != null)
      e.getMediaEngine().unregisterAudioFrameObserver(mic);
    _mic = null;
    if (e != null) {
      await e.leaveChannel();
      await e.release();
    }
    await _remote.close();
  }

  @override
  Widget? localView() {
    final e = _engine;
    if (e == null) return null;
    return AgoraVideoView(
      controller: VideoViewController(
        rtcEngine: e,
        canvas: const VideoCanvas(uid: 0),
      ),
    );
  }

  @override
  Widget? remoteView() {
    final e = _engine;
    final uid = _remoteUid;
    final pass = _pass;
    if (e == null || uid == null || pass == null) return null;
    return AgoraVideoView(
      controller: VideoViewController.remote(
        rtcEngine: e,
        canvas: VideoCanvas(uid: uid),
        connection: RtcConnection(channelId: pass.channel),
      ),
    );
  }
}

/// Starts a call from a chat and opens the call screen.
Future<void> startCall(
  BuildContext context, {
  required String conversationId,
  required String peerName,
  String? peerAvatar,
  required bool video,
}) async {
  try {
    final (call, pass) = await context.read<FliqApi>().startCall(
      conversationId,
      video ? 'video' : 'voice',
    );
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => CallScreen(
          call: call,
          pass: pass,
          peerName: peerName,
          peerAvatar: peerAvatar,
        ),
      ),
    );
  } on ApiException catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}

/// Shows a ringing call (from a live signal or a tapped push).
Future<void> showIncomingCall(
  BuildContext context, {
  required String callId,
  String peerName = 'Someone',
  String? peerAvatar,
}) async {
  CallInfo call;
  try {
    call = await context.read<FliqApi>().call(callId);
  } catch (_) {
    return;
  }
  if (call.status != 'ringing' || !context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) =>
          CallScreen(call: call, peerName: peerName, peerAvatar: peerAvatar),
    ),
  );
}

/// One call, full screen. The caller arrives with a [pass] and waits; the
/// person being called sees Accept and Decline.
class CallScreen extends StatefulWidget {
  const CallScreen({
    super.key,
    required this.call,
    required this.peerName,
    this.peerAvatar,
    this.pass,
  });

  final CallInfo call;
  final String peerName;
  final String? peerAvatar;

  /// Given when this phone started the call.
  final CallPass? pass;

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  late CallInfo _call = widget.call;
  CallEngine? _engine;
  bool _remoteHere = false;
  bool _muted = false;
  late bool _speaker = widget.call.isVideo;
  late bool _cameraOn = widget.call.isVideo;
  DateTime? _connectedAt;
  Timer? _tick;
  Timer? _poll;
  Timer? _ringTimeout;
  StreamSubscription<LiveSignal>? _signals;
  StreamSubscription<bool>? _remoteSub;
  bool _closing = false;

  /// FLIQ VOICE BRIDGE for this call.
  CallTranslator? _translator;
  String _myId = '';

  FliqApi get _api => context.read<FliqApi>();
  bool get _incoming => widget.pass == null;

  @override
  void initState() {
    super.initState();
    _myId = context.read<AuthState?>()?.user?.id ?? '';
    _translator = CallTranslator(
      api: _api,
      callId: _call.id,
      myId: _myId,
      player: voicePlayerOf(context),
      signals: context.read<LiveUpdates?>()?.signals,
    )..load();
    _signals = context.read<LiveUpdates?>()?.signals.listen((s) {
      if (s.event == 'call' && s.payload['callId'] == _call.id) _refresh();
    });
    // Backup for missed live updates while the call rings.
    _poll = Timer.periodic(const Duration(seconds: 3), (_) {
      if (_call.status == 'ringing') _refresh();
    });
    if (!_incoming) {
      HapticFeedback.mediumImpact();
      _connect(widget.pass!);
      // Nobody answered: stop ringing (counts as missed).
      _ringTimeout = Timer(const Duration(seconds: 45), () {
        if (_call.status == 'ringing') _hangUp();
      });
    } else {
      HapticFeedback.heavyImpact();
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    _poll?.cancel();
    _ringTimeout?.cancel();
    _signals?.cancel();
    _remoteSub?.cancel();
    _translator?.dispose();
    _engine?.leave();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final c = await _api.call(_call.id);
      if (!mounted) return;
      setState(() => _call = c);
      if (c.status == 'active') _startClock();
      if (c.isOver) _finish();
    } catch (_) {}
  }

  Future<void> _connect(CallPass pass) async {
    final engine = callEngineOf(context);
    _engine = engine;
    _remoteSub = engine.remote.listen((here) {
      if (!mounted) return;
      setState(() => _remoteHere = here);
      if (here) _startClock();
      _tellTranslator();
    });
    try {
      final ok = await engine.join(pass, video: _call.isVideo);
      if (!ok) {
        _toast(
          _call.isVideo
              ? 'Allow the camera and microphone to make video calls.'
              : 'Allow the microphone to make calls.',
        );
        await _hangUp();
      }
    } catch (_) {
      _toast("Couldn't connect the call.");
      await _hangUp();
    }
  }

  /// Keeps translation in step with the call: on only while connected and
  /// not muted.
  void _tellTranslator() => _translator?.attach(
    _engine,
    live: _connectedAt != null && !_closing,
    muted: _muted,
  );

  Future<void> _allowVoice() async {
    try {
      await _translator?.update({'shareVoice': true});
    } on ApiException catch (e) {
      if (mounted) await showTranslateProblem(context, e);
    } catch (_) {}
  }

  void _startClock() {
    if (_connectedAt != null) return;
    _ringTimeout?.cancel();
    _connectedAt = DateTime.now();
    WidgetsBinding.instance.addPostFrameCallback((_) => _tellTranslator());
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    if (mounted) setState(() {});
  }

  Future<void> _answer() async {
    try {
      final (c, pass) = await _api.answerCall(_call.id);
      if (!mounted) return;
      setState(() => _call = c);
      await _connect(pass);
    } on ApiException catch (e) {
      _toast(e.message);
      _finish();
    }
  }

  void _mark(String status) {
    if (!mounted) return;
    setState(
      () => _call = CallInfo(
        id: _call.id,
        conversationId: _call.conversationId,
        callerId: _call.callerId,
        type: _call.type,
        status: status,
        answeredAt: _call.answeredAt,
      ),
    );
  }

  Future<void> _decline() async {
    _mark('declined');
    try {
      await _api.declineCall(_call.id);
    } catch (_) {}
    _finish();
  }

  Future<void> _hangUp() async {
    final ringing = _call.status == 'ringing' && _connectedAt == null;
    _mark(ringing && !_incoming ? 'missed' : 'ended');
    try {
      await _api.endCall(_call.id);
    } catch (_) {}
    _finish();
  }

  void _finish() {
    if (_closing) return;
    _closing = true;
    _tick?.cancel();
    _poll?.cancel();
    _translator?.attach(null, live: false, muted: true);
    _engine?.leave();
    _engine = null;
    Future.delayed(const Duration(milliseconds: 900), () {
      if (mounted) Navigator.of(context).maybePop();
    });
    if (mounted) setState(() {});
  }

  void _toast(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  String get _statusText {
    switch (_call.status) {
      case 'declined':
        return 'Declined';
      case 'missed':
        return 'No answer';
      case 'ended':
        return 'Call ended';
    }
    if (_closing) return 'Call ended';
    final at = _connectedAt;
    if (at != null) {
      final d = DateTime.now().difference(at);
      final m = d.inMinutes.toString();
      final s = (d.inSeconds % 60).toString().padLeft(2, '0');
      return '$m:$s';
    }
    if (_incoming && _call.status == 'ringing') {
      return _call.isVideo ? 'Incoming video call' : 'Incoming voice call';
    }
    return _call.status == 'active' ? 'Connecting…' : 'Ringing…';
  }

  @override
  Widget build(BuildContext context) {
    final engine = _engine;
    final remoteVideo = _call.isVideo && _remoteHere
        ? engine?.remoteView()
        : null;
    final localVideo = _call.isVideo && _cameraOn ? engine?.localView() : null;
    final ringingIn = _incoming && _call.status == 'ringing' && !_closing;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (remoteVideo != null)
            remoteVideo
          else
            const DecoratedBox(
              decoration: BoxDecoration(gradient: FliqColors.brandDiagonal),
            ),
          if (remoteVideo == null)
            Container(color: Colors.black.withValues(alpha: 0.45)),
          SafeArea(
            child: Column(
              children: [
                const SizedBox(height: 40),
                if (remoteVideo == null) ...[
                  Avatar(
                    url: widget.peerAvatar,
                    name: widget.peerName,
                    size: 112,
                  ),
                  const SizedBox(height: 18),
                ],
                Text(
                  widget.peerName,
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _statusText,
                  key: const Key('call_status'),
                  style: const TextStyle(fontSize: 15, color: Colors.white70),
                ),
                const Spacer(),
                if (_translator != null && !ringingIn)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                    child: ChangeNotifierProvider.value(
                      value: _translator!,
                      child: CallSubtitles(
                        myId: _myId,
                        peerName: widget.peerName,
                        onAllow: _allowVoice,
                      ),
                    ),
                  ),
                if (ringingIn)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _RoundAction(
                        key: const Key('call_decline'),
                        icon: Icons.call_end_rounded,
                        label: 'Decline',
                        color: FliqColors.danger,
                        onTap: _decline,
                      ),
                      _RoundAction(
                        key: const Key('call_accept'),
                        icon: _call.isVideo
                            ? Icons.videocam_rounded
                            : Icons.call_rounded,
                        label: 'Accept',
                        color: FliqColors.success,
                        onTap: _answer,
                      ),
                    ],
                  )
                else
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 18,
                    runSpacing: 14,
                    children: [
                      _RoundAction(
                        key: const Key('call_mute'),
                        icon: _muted
                            ? Icons.mic_off_rounded
                            : Icons.mic_rounded,
                        label: _muted ? 'Unmute' : 'Mute',
                        selected: _muted,
                        onTap: () {
                          setState(() => _muted = !_muted);
                          _engine?.setMuted(_muted);
                          _tellTranslator();
                        },
                      ),
                      _RoundAction(
                        key: const Key('call_translate'),
                        icon: Icons.translate_rounded,
                        label: 'Translate',
                        selected:
                            (_translator?.subtitlesOn ?? false) ||
                            (_translator?.sharing ?? false),
                        onTap: _closing || _translator == null
                            ? null
                            : () async {
                                await showCallTranslateSheet(
                                  context,
                                  translator: _translator!,
                                  peerName: widget.peerName,
                                );
                                if (mounted) setState(() {});
                              },
                      ),
                      _RoundAction(
                        key: const Key('call_speaker'),
                        icon: Icons.volume_up_rounded,
                        label: 'Speaker',
                        selected: _speaker,
                        onTap: () {
                          setState(() => _speaker = !_speaker);
                          _engine?.setSpeaker(_speaker);
                        },
                      ),
                      if (_call.isVideo) ...[
                        _RoundAction(
                          key: const Key('call_camera'),
                          icon: _cameraOn
                              ? Icons.videocam_rounded
                              : Icons.videocam_off_rounded,
                          label: 'Camera',
                          selected: !_cameraOn,
                          onTap: () {
                            setState(() => _cameraOn = !_cameraOn);
                            _engine?.setCamera(_cameraOn);
                          },
                        ),
                        _RoundAction(
                          key: const Key('call_flip'),
                          icon: Icons.cameraswitch_rounded,
                          label: 'Flip',
                          onTap: () => _engine?.switchCamera(),
                        ),
                      ],
                      _RoundAction(
                        key: const Key('call_end'),
                        icon: Icons.call_end_rounded,
                        label: 'End',
                        color: FliqColors.danger,
                        onTap: _closing ? null : _hangUp,
                      ),
                    ],
                  ),
                const SizedBox(height: 36),
              ],
            ),
          ),
          if (localVideo != null)
            Positioned(
              right: 16,
              top: MediaQuery.paddingOf(context).top + 16,
              width: 110,
              height: 160,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: localVideo,
              ),
            ),
        ],
      ),
    );
  }
}

class _RoundAction extends StatelessWidget {
  const _RoundAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color? color;
  final bool selected;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Material(
        color:
            color ??
            (selected ? Colors.white : Colors.white.withValues(alpha: 0.18)),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 64,
            height: 64,
            child: Icon(
              icon,
              size: 28,
              color: selected && color == null ? Colors.black : Colors.white,
            ),
          ),
        ),
      ),
      const SizedBox(height: 6),
      Text(label, style: const TextStyle(fontSize: 12, color: Colors.white70)),
    ],
  );
}
