import 'dart:async';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/fliq_user.dart';
import '../../core/data/fliq_api.dart';
import '../../core/data/live_fans_api.dart';
import '../../core/data/eventverse_api.dart';
import '../../core/models/event.dart';
import '../../core/models/live.dart';
import '../../core/networking/api_exception.dart';
import '../feed/format.dart';
import '../events/event_interact_sheet.dart';
import '../family/family_guard.dart';
import 'fan_club.dart';
import 'gift_fx.dart';
import 'gift_ranking.dart';
import 'gift_cache.dart';
import 'host_gifts.dart';
import 'live_goal.dart';
import 'screen_share.dart';
import '../../core/ui/pip.dart';

import 'package:share_plus/share_plus.dart';

import '../../core/config/app_config.dart';
import '../../core/ui/fliq_icons.dart';
import '../../core/ui/fliq_widgets.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/glass.dart';
import '../../core/ui/safety.dart';

/// One LIVE room. The host sends their camera (or only their voice in an
/// audio room); guests the host lets on stage join them; everyone else
/// watches and listens. Video and voice go through Agora using short-lived
/// passes from the FLIQ server. Chat, gifts and who may be on stage go
/// through the FLIQ server, which keeps every coin and diamond.
class LiveRoomScreen extends StatefulWidget {
  const LiveRoomScreen({super.key, required this.room, required this.isHost});

  final LiveRoom room;
  final bool isHost;

  @override
  State<LiveRoomScreen> createState() => _LiveRoomScreenState();
}

enum _VideoState { connecting, waitingForHost, playing, unavailable }

const _brandGradient = LinearGradient(
  colors: [FliqColors.fill, Color(0xFF33393F)],
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
);

class _LiveRoomScreenState extends State<LiveRoomScreen> {
  late final FliqApi _api = context.read<FliqApi>();
  late final AppLifecycleListener _lifecycle;
  late final String? _myUsername = context.read<AuthState>().user?.username;
  RtcEngine? _engine;
  RoomPass? _pass;
  _VideoState _video = _VideoState.connecting;
  String? _videoError;
  bool _ended = false;

  /// People actually sending video or voice right now, by Agora id.
  final Set<int> _online = {};

  /// Who is talking (Agora id → loudness 0-255); 0 is me.
  final Map<int, int> _volumes = {};

  // Stage
  StageState? _stage;
  bool _publishing = false; // I'm sending camera/voice
  bool _stageBusy = false;
  bool _micOn = true;
  bool _inviteShown = false;

  // Sharing the phone's screen (host)
  bool _sharing = false;
  bool _shareBusy = false;

  /// Shapes of the videos coming in (width / height), by Agora id.
  final Map<int, double> _shapes = {};

  /// A teen's LIVE ends when their screen time does.
  late final FamilyGuard? _family = context.read<FamilyGuard?>();

  // PK battle
  String? _relayFor; // battle id my camera is being relayed for
  String? _pkPrompted; // battle id I was already asked about
  Timer? _tick; // redraws the countdown each second

  // Chat
  final List<LiveChatEvent> _chat = [];
  final GiftFxController _gifts = GiftFxController();
  String? _lastEventId;
  bool _chatLoaded = false;
  Timer? _receivedPoll;
  LiveGiftSummary? _received; // host: gifts so far in this LIVE
  Timer? _chatPoll;
  Timer? _stagePoll;
  final _message = TextEditingController();
  final _chatScroll = ScrollController();

  // FLIQ EVENTVERSE: when this LIVE is one of an event's rooms
  EventRoomContext? _event;
  int? _focusUid; // the camera picked from the event's cameras
  Timer? _presence;

  bool get _isAudio => widget.room.isAudio;

  /// Room the host's row under the header takes (gifts and tools).
  double get _rowSpace => _hostRow() == null ? 0 : 50;

  @override
  void initState() {
    super.initState();
    _myUsername; // read now; dispose can't look it up
    _family;
    Pip.instance.active.addListener(_onPip);
    Pip.instance.closed.addListener(_onPipClosed);
    _lifecycle = AppLifecycleListener(
      onResume: () => _engine?.muteAllRemoteAudioStreams(false),
    );
    if (!widget.isHost) _api.joinLive(widget.room.id).ignore();
    unawaited(GiftCache.instance.warmUp(_api));
    if (widget.isHost) {
      _fetchReceived();
      // Also on its own, so the total is right even if a gift's own message
      // never reached this phone.
      _receivedPoll = Timer.periodic(
        const Duration(seconds: 6),
        (_) => _fetchReceived(),
      );
    }
    _fetchChat();
    _chatPoll = Timer.periodic(const Duration(seconds: 2), (_) => _fetchChat());
    _fetchStage();
    _loadEvent();
    _stagePoll = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _fetchStage(),
    );
    if (widget.room.playsInApp) {
      _startVideo();
    } else {
      _video = _VideoState.unavailable;
      _videoError = 'This LIVE was started on the website. Watch it there; chat and gifts work here.';
    }
  }

  void _onPip() {
    if (mounted) setState(() {});
  }

  /// The small window was closed: the LIVE goes quiet until the app is back.
  void _onPipClosed() => _engine?.muteAllRemoteAudioStreams(true);

  /// Viewers keep watching in a small window when they leave the app. Not
  /// while on camera, and not for voice rooms (nothing to watch).
  void _syncPip() {
    if (Pip.instance.active.value) return;
    if (_video == _VideoState.playing &&
        !_ended &&
        !_isAudio &&
        !_publishing &&
        !widget.isHost &&
        (ModalRoute.isCurrentOf(context) ?? true)) {
      Pip.instance.offer(this, aspect: 9 / 16);
    } else {
      Pip.instance.withdraw(this);
    }
  }

  @override
  void dispose() {
    Pip.instance.withdraw(this);
    Pip.instance.active.removeListener(_onPip);
    Pip.instance.closed.removeListener(_onPipClosed);
    _lifecycle.dispose();
    _chatPoll?.cancel();
    _stagePoll?.cancel();
    _tick?.cancel();
    _presence?.cancel();
    _message.dispose();
    _chatScroll.dispose();
    _receivedPoll?.cancel();
    _gifts.dispose();
    if (_sharing) ScreenShare.stopMicService();
    if (widget.isHost && !_ended && _family?.lock != null) {
      _api.endLive(widget.room.id).ignore();
    }
    final engine = _engine;
    if (engine != null) {
      engine.leaveChannel().then((_) => engine.release()).ignore();
    }
    if (!widget.isHost && !_ended) {
      if (_stage?.myStatus == 'accepted') {
        _leaveStageOnServer().ignore();
      }
      _api.leaveLive(widget.room.id).ignore();
    }
    super.dispose();
  }

  // ---- Video and voice (Agora) ----

  Future<bool> _askPermissions() async {
    final wanted = [Permission.microphone, if (!_isAudio) Permission.camera];
    final granted = await wanted.request();
    return granted.values.every((s) => s.isGranted);
  }

  ChannelMediaOptions _options(bool publish) => ChannelMediaOptions(
    clientRoleType: publish
        ? ClientRoleType.clientRoleBroadcaster
        : ClientRoleType.clientRoleAudience,
    channelProfile: ChannelProfileType.channelProfileLiveBroadcasting,
    publishCameraTrack: publish && !_isAudio && !_sharing,
    publishMicrophoneTrack: publish,
    publishScreenCaptureVideo: publish && _sharing,
    publishScreenCaptureAudio: publish && _sharing,
    // Low-latency viewing (about a second) instead of ultra-low; it's cheaper per minute.
    audienceLatencyLevel:
        AudienceLatencyLevelType.audienceLatencyLevelLowLatency,
  );

  Future<void> _startVideo() async {
    try {
      if (widget.isHost && !await _askPermissions()) {
        throw _VideoProblem(
          _isAudio
              ? 'FLIQ needs your microphone to start an audio room.'
              : 'FLIQ needs your camera and microphone to go LIVE.',
        );
      }
      final pass = await _api.roomPass(widget.room.id);
      final engine = createAgoraRtcEngine();
      await engine.initialize(
        RtcEngineContext(
          appId: pass.appId,
          channelProfile: ChannelProfileType.channelProfileLiveBroadcasting,
        ),
      );
      engine.registerEventHandler(
        RtcEngineEventHandler(
          onJoinChannelSuccess: (_, _) {
            if (mounted && widget.isHost) {
              setState(() => _video = _VideoState.playing);
            }
          },
          onUserJoined: (_, uid, _) {
            if (!mounted) return;
            setState(() {
              _online.add(uid);
              if (uid == pass.hostUid) _video = _VideoState.playing;
            });
          },
          onUserOffline: (_, uid, _) {
            if (!mounted) return;
            setState(() {
              _online.remove(uid);
              if (uid == pass.hostUid) _video = _VideoState.waitingForHost;
            });
          },
          onAudioVolumeIndication: (_, speakers, _, _) {
            if (!mounted) return;
            setState(() {
              for (final s in speakers) {
                _volumes[s.uid ?? 0] = s.volume ?? 0;
              }
            });
          },
          onVideoSizeChanged: (_, _, uid, width, height, rotation) {
            if (!mounted || width == 0 || height == 0) return;
            final shape = rotation % 180 == 0 ? width / height : height / width;
            if (_shapes[uid] != shape) setState(() => _shapes[uid] = shape);
          },
          onPermissionError: (type) {
            if (type == PermissionType.screenCapture) _stopSharing();
          },
          onLocalVideoStateChanged: (source, state, _) {
            // Stopped from the phone's own controls, or never allowed.
            if (isScreenSource(source) &&
                (state == LocalVideoStreamState.localVideoStreamStateStopped ||
                    state ==
                        LocalVideoStreamState.localVideoStreamStateFailed)) {
              _stopSharing();
            }
          },
          onTokenPrivilegeWillExpire: (_, _) async {
            try {
              final fresh = await _api.roomPass(widget.room.id);
              await engine.renewToken(fresh.token);
            } catch (_) {}
          },
          onError: (err, msg) => debugPrint('Agora error $err $msg'),
        ),
      );
      if (_isAudio) {
        await engine.disableVideo();
      } else {
        await engine.enableVideo();
      }
      await engine.enableAudioVolumeIndication(
        interval: 400,
        smooth: 3,
        reportVad: true,
      );
      final publish = pass.canSendVideo;
      await engine.setClientRole(
        role: publish
            ? ClientRoleType.clientRoleBroadcaster
            : ClientRoleType.clientRoleAudience,
      );
      if (publish && !_isAudio) await engine.startPreview();
      await engine.joinChannel(
        token: pass.token,
        channelId: pass.channel,
        uid: pass.uid,
        options: _options(publish),
      );
      if (!mounted) {
        await engine.leaveChannel();
        await engine.release();
        return;
      }
      setState(() {
        _engine = engine;
        _pass = pass;
        _publishing = publish;
        if (!widget.isHost && _video == _VideoState.connecting) {
          _video = _VideoState.waitingForHost;
        }
      });
    } on _VideoProblem catch (e) {
      _showVideoError(e.message);
    } on ApiException catch (e) {
      _showVideoError(e.message);
    } catch (_) {
      _showVideoError("Couldn't connect to the LIVE.");
    }
  }

  void _showVideoError(String message) {
    if (!mounted) return;
    setState(() {
      _video = _VideoState.unavailable;
      _videoError = message;
    });
  }

  /// Switches between sending (on stage) and only receiving, with a new pass
  /// that allows it.
  Future<void> _setPublishing(bool publish) async {
    final engine = _engine;
    if (engine == null || publish == _publishing) return;
    if (publish && !await _askPermissions()) {
      _toast(
        'Allow the microphone${_isAudio ? '' : ' and camera'} to join the stage.',
      );
      await _leaveStageOnServer();
      return;
    }
    try {
      final pass = await _api.roomPass(widget.room.id);
      await engine.renewToken(pass.token);
      await engine.setClientRole(
        role: publish
            ? ClientRoleType.clientRoleBroadcaster
            : ClientRoleType.clientRoleAudience,
      );
      if (!_isAudio) {
        if (publish) {
          await engine.startPreview();
        } else {
          await engine.stopPreview();
        }
      }
      await engine.updateChannelMediaOptions(_options(publish));
      if (publish) await engine.muteLocalAudioStream(false);
      if (mounted) {
        setState(() {
          _pass = pass;
          _publishing = publish;
          _micOn = true;
        });
      }
    } catch (_) {
      _toast("Couldn't switch your camera or microphone. Try again.");
    }
  }

  Future<void> _toggleMic() async {
    final engine = _engine;
    if (engine == null) return;
    if (!_micOn && (_stage?.myMutedByHost ?? false)) {
      _toast('The host muted you.');
      return;
    }
    await engine.muteLocalAudioStream(_micOn);
    setState(() => _micOn = !_micOn);
  }

  // ---- Sharing the screen (host) ----

  Future<void> _startSharing() async {
    final engine = _engine;
    if (engine == null || _sharing || _shareBusy) return;
    if (!await confirmScreenShare(context) || !mounted) return;
    // A battle can start while the question is open.
    if (_stage?.pk?.isActive ?? false) {
      _toast("You can't share your screen during a PK battle.");
      return;
    }
    _shareBusy = true;
    setState(() => _sharing = true);
    try {
      // The phone would mute a LIVE that isn't on screen without this.
      await ScreenShare.startMicService();
      await engine.startScreenCapture(ScreenShare.capture);
      await engine.updateChannelMediaOptions(_options(true));
      await engine.stopPreview();
    } catch (_) {
      _shareBusy = false;
      await _stopSharing();
      _toast("Couldn't share your screen. Try again.");
      return;
    }
    _shareBusy = false;
    // Refused while this was still starting: the camera is back on already.
    if (!_sharing) await _backToCamera(engine);
  }

  Future<void> _stopSharing() async {
    final engine = _engine;
    if (engine == null || !_sharing || !mounted) return;
    setState(() => _sharing = false);
    if (!_shareBusy) await _backToCamera(engine);
  }

  Future<void> _backToCamera(RtcEngine engine) async {
    ScreenShare.stopMicService();
    try {
      await engine.stopScreenCapture();
    } catch (_) {
      // It had stopped by itself.
    }
    try {
      await engine.startPreview();
      await engine.updateChannelMediaOptions(_options(true));
    } catch (_) {
      _toast("Couldn't turn your camera back on.");
    }
  }

  // ---- Stage (FLIQ server) ----

  Future<void> _fetchStage() async {
    try {
      final stage = await _api.stage(widget.room.id);
      if (!mounted) return;
      final before = _stage;
      setState(() => _stage = stage);
      _syncPk(stage.pk);

      if (stage.status != 'live' && !widget.isHost) {
        _ended = true;
        _toast('This LIVE has ended.');
        Navigator.of(context).maybePop();
        return;
      }
      if (widget.isHost) return;

      final onStage = stage.myStatus == 'accepted';
      if (onStage != _publishing && !_stageBusy) {
        _stageBusy = true;
        await _setPublishing(onStage);
        _stageBusy = false;
        if (onStage && before?.myStatus != 'accepted') {
          _toast("You're on stage.");
        }
      }
      // The host muted me: turn my microphone off.
      if (onStage && stage.myMutedByHost && _micOn && _engine != null) {
        await _engine!.muteLocalAudioStream(true);
        if (mounted) setState(() => _micOn = false);
      }
      if (stage.myStatus == 'invited' && !_inviteShown) {
        _inviteShown = true;
        _answerInvite();
      }
    } catch (_) {
      // A missed poll is fine; the next one catches up.
    }
  }

  Future<void> _answerInvite() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Join the stage?'),
        content: Text('@${widget.room.host.username} invited you to join.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Join'),
          ),
        ],
      ),
    );
    try {
      await _api.respondToInvite(widget.room.id, yes == true);
      _fetchStage();
    } on ApiException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _leaveStageOnServer() async {
    final me = _myUsername;
    if (me != null) await _api.removeGuest(widget.room.id, me);
  }

  /// Viewer's stage button: ask, take back the request, or leave the stage.
  Future<void> _stageButton() async {
    final status = _stage?.myStatus ?? 'none';
    try {
      if (status == 'accepted') {
        await _leaveStageOnServer();
      } else if (status == 'requested') {
        await _api.cancelStageRequest(widget.room.id);
      } else if (status == 'invited') {
        await _api.respondToInvite(widget.room.id, true);
      } else {
        await _api.requestStage(widget.room.id);
        _toast('Asked the host to let you on stage.');
      }
      await _fetchStage();
    } on ApiException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _openRequests() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF161616),
      builder: (_) => _RequestsSheet(
        api: _api,
        liveId: widget.room.id,
        load: () async => (await _api.stage(widget.room.id)).requests,
        onChanged: _fetchStage,
      ),
    );
  }

  /// Host: what to do with someone on stage.
  Future<void> _seatMenu(StageSeat seat) async {
    if (!widget.isHost) return;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF161616),
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text('@${seat.user.username}'),
              subtitle: const Text('On stage'),
            ),
            ListTile(
              leading: Icon(seat.mutedByHost ? Icons.mic : Icons.mic_off),
              title: Text(seat.mutedByHost ? 'Unmute' : 'Mute'),
              onTap: () => Navigator.pop(c, 'mute'),
            ),
            ListTile(
              leading: const Icon(Icons.person_remove),
              title: const Text('Remove from stage'),
              onTap: () => Navigator.pop(c, 'remove'),
            ),
          ],
        ),
      ),
    );
    try {
      if (action == 'mute') {
        await _api.setGuestMuted(
          widget.room.id,
          seat.user.username,
          !seat.mutedByHost,
        );
      } else if (action == 'remove') {
        await _api.removeGuest(widget.room.id, seat.user.username);
      }
      await _fetchStage();
    } on ApiException catch (e) {
      _toast(e.message);
    }
  }

  // ---- PK battles ----

  void _syncPk(PkBattle? pk) {
    final active = pk?.isActive ?? false;
    if (active && _tick == null) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else if (!active && _tick != null) {
      _tick?.cancel();
      _tick = null;
    }

    if (active && _sharing) {
      _stopSharing();
      _toast('Your camera is back on for the PK battle.');
    }
    if (widget.isHost) {
      if (active && _relayFor != pk!.id) _startRelay(pk.id);
      if (!active && _relayFor != null) _stopRelay();
    }
    if (pk != null && pk.canRespond && _pkPrompted != pk.id) {
      _pkPrompted = pk.id;
      _answerPk(pk);
    }
  }

  /// Sends my camera into the other room so its viewers see me too.
  Future<void> _startRelay(String pkId) async {
    final engine = _engine;
    if (engine == null) return;
    _relayFor = pkId;
    try {
      final r = await _api.pkRelay(pkId);
      final src = (r['source'] as Map).cast<String, dynamic>();
      final dest = (r['destination'] as Map).cast<String, dynamic>();
      await engine.startOrUpdateChannelMediaRelay(
        ChannelMediaRelayConfiguration(
          srcInfo: ChannelMediaInfo(
            channelName: src['channel'] as String,
            uid: 0,
            token: src['token'] as String,
          ),
          destInfos: [
            ChannelMediaInfo(
              channelName: dest['channel'] as String,
              uid: (dest['uid'] as num).toInt(),
              token: dest['token'] as String,
            ),
          ],
          destCount: 1,
        ),
      );
    } catch (_) {
      _relayFor = null; // try again on the next poll
    }
  }

  Future<void> _stopRelay() async {
    _relayFor = null;
    try {
      await _engine?.stopChannelMediaRelay();
    } catch (_) {}
  }

  Future<void> _answerPk(PkBattle pk) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('PK challenge!'),
        content: Text(
          '@${pk.them.host.username} wants to battle. Gifts in each room count as points.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Decline'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Accept'),
          ),
        ],
      ),
    );
    try {
      await _api.respondToPk(pk.id, yes == true);
      _fetchStage();
    } on ApiException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _openChallenge() async {
    final picked = await showModalBottomSheet<({String roomId, int seconds})>(
      context: context,
      backgroundColor: const Color(0xFF161616),
      builder: (_) => _ChallengeSheet(api: _api),
    );
    if (picked == null) return;
    try {
      await _api.challenge(picked.roomId, durationSec: picked.seconds);
      _toast('Challenge sent. They have 30 seconds to accept.');
      _fetchStage();
    } on ApiException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _endPk(PkBattle pk) async {
    try {
      await _api.endPk(pk.id);
      _fetchStage();
    } on ApiException catch (e) {
      _toast(e.message);
    }
  }

  /// Both hosts side by side while a battle runs (and while its result shows).
  Widget _pkStage(PkBattle pk) {
    final pass = _pass;
    final ours = _camera(
      uid: pass?.hostUid ?? 0,
      user: widget.room.host,
      isMe: widget.isHost,
    );
    final theirs = _camera(uid: pk.them.uid ?? -1, user: pk.them.host);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(top: 124 + _rowSpace),
        child: AspectRatio(
          aspectRatio: 3 / 2,
          child: Row(
            children: [
              Expanded(child: ClipRect(child: ours)),
              const SizedBox(width: 2),
              Expanded(child: ClipRect(child: theirs)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pkBar(PkBattle pk) {
    final total = pk.us.score + pk.them.score;
    final share = total == 0 ? 0.5 : pk.us.score / total;
    final left = pk.secondsLeft;
    final String label = switch (pk.status) {
      'invited' =>
        pk.waitingForAnswer
            ? 'Waiting for @${pk.them.host.username}...'
            : 'PK invite from @${pk.them.host.username}',
      'active' => 'PK ${left ~/ 60}:${(left % 60).toString().padLeft(2, '0')}',
      _ => switch (pk.result) {
        'us' => '@${pk.us.host.username} wins!',
        'them' => '@${pk.them.host.username} wins!',
        _ => "It's a draw",
      },
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        children: [
          Row(
            children: [
              const Icon(Icons.sports_mma, size: 16, color: Color(0xFFFFD54F)),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  label,
                  key: const Key('pk_label'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              if (pk.canEnd || pk.waitingForAnswer)
                TextButton(
                  onPressed: () => _endPk(pk),
                  child: Text(pk.waitingForAnswer ? 'Cancel' : 'End PK'),
                ),
            ],
          ),
          if (pk.status != 'invited')
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                height: 20,
                child: Row(
                  children: [
                    Expanded(
                      flex: (share * 1000).round().clamp(1, 999),
                      child: Container(
                        color: FliqColors.like,
                        alignment: Alignment.centerLeft,
                        padding: const EdgeInsets.only(left: 6),
                        child: Text(
                          formatCount(pk.us.score),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      flex: ((1 - share) * 1000).round().clamp(1, 999),
                      child: Container(
                        color: const Color(0xFF3B82F6),
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 6),
                        child: Text(
                          formatCount(pk.them.score),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (pk.us.topGifters.isNotEmpty || pk.them.topGifters.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                children: [
                  for (final g in pk.us.topGifters)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Avatar(
                        url: g.user.avatarUrl,
                        name: g.user.displayName,
                        size: 22,
                      ),
                    ),
                  const Spacer(),
                  for (final g in pk.them.topGifters)
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Avatar(
                        url: g.user.avatarUrl,
                        name: g.user.displayName,
                        size: 22,
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  // ---- Chat (FLIQ server) ----

  Future<void> _fetchChat() async {
    try {
      final events = await _api.liveChat(widget.room.id, since: _lastEventId);
      // The first answer is what was said before I came in. In a new room it's
      // empty, and the very first gift must still play.
      final firstLoad = !_chatLoaded;
      _chatLoaded = true;
      if (!mounted || events.isEmpty) return;
      // Play gifts as they arrive; joining a room doesn't replay old ones.
      if (!firstLoad) {
        _gifts.reduceMotion = MediaQuery.of(context).disableAnimations;
        var newGift = false;
        final seenIds = _chat.map((e) => e.id).toSet();
        for (final e in events) {
          if (e.type != 'gift' || seenIds.contains(e.id)) continue;
          _gifts.push(e);
          newGift = true;
        }
        if (newGift && widget.isHost) _fetchReceived();
      }
      setState(() {
        final seen = _chat.map((e) => e.id).toSet();
        _chat.addAll(
          events.where((e) => !seen.contains(e.id) && e.type != 'reaction'),
        );
        if (_chat.length > 200) _chat.removeRange(0, _chat.length - 200);
        _lastEventId = events.last.id;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_chatScroll.hasClients) {
          _chatScroll.jumpTo(_chatScroll.position.maxScrollExtent);
        }
      });
    } catch (_) {}
  }

  Future<void> _fetchReceived() async {
    try {
      final received = await _api.liveGifts(widget.room.id);
      if (mounted) setState(() => _received = received);
    } catch (_) {
      // The next gift loads it again.
    }
  }

  void _openReceived() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF161616),
      builder: (_) => HostGiftsSheet(api: _api, liveId: widget.room.id),
    );
  }

  // ---- Goal, gift ranking and Fan Club ----

  Future<void> _sheet(Widget child) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF161616),
    builder: (_) => child,
  );

  void _openGoal() {
    final goal = _stage?.goal;
    if (widget.isHost) {
      _sheet(
        LiveGoalEditor(
          api: _api,
          liveId: widget.room.id,
          goal: goal,
          onChanged: _fetchStage,
        ),
      );
    } else if (goal != null) {
      _sheet(
        LiveGoalSheet(
          api: _api,
          liveId: widget.room.id,
          goal: goal,
          onSent: _fetchChat,
        ),
      );
    }
  }

  void _openRanking() => _sheet(
    GiftRankingSheet(
      api: _api,
      liveId: widget.room.id,
      onSendGift: widget.isHost || !widget.room.giftsEnabled
          ? null
          : _openGifts,
    ),
  );

  void _openFanClub() => _sheet(
    FanClubSheet(
      api: _api,
      username: widget.room.host.username,
      liveId: widget.room.giftsEnabled ? widget.room.id : null,
      onChanged: () {
        _fetchStage();
        _fetchChat();
      },
    ),
  );

  Future<void> _share() async {
    final link = Uri.parse(AppConfig.siteUrl)
        .resolve('/live/${widget.room.id}')
        .toString();
    await SharePlus.instance.share(ShareParams(text: link));
  }

  /// Host, under the header: gifts so far, and the camera and mic buttons.
  Widget? _hostRow() {
    Widget tool({
      Key? key,
      required String tip,
      required IconData icon,
      required VoidCallback onTap,
    }) => IconButton(
      key: key,
      tooltip: tip,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 42, height: 42),
      padding: EdgeInsets.zero,
      onPressed: onTap,
      icon: Icon(icon, size: 22, color: Colors.white),
    );
    final pk = _stage?.pk;
    final tools = [
      if (widget.isHost &&
          !_isAudio &&
          _engine != null &&
          _stage != null &&
          pk == null &&
          !_sharing)
        tool(
          key: const Key('pk_button'),
          tip: 'Start a PK battle',
          icon: Icons.sports_mma,
          onTap: _openChallenge,
        ),
      if (widget.isHost &&
          _publishing &&
          !_isAudio &&
          ScreenShare.supported &&
          !(pk?.isActive ?? false))
        tool(
          key: const Key('share_screen_button'),
          tip: _sharing ? 'Stop sharing your screen' : 'Share your screen',
          icon: _sharing
              ? Icons.stop_screen_share_outlined
              : Icons.screen_share_outlined,
          onTap: _sharing ? _stopSharing : _startSharing,
        ),
      if (_publishing && !_isAudio && !_sharing)
        tool(
          tip: 'Flip camera',
          icon: Icons.cameraswitch,
          onTap: () => _engine?.switchCamera(),
        ),
      if (_publishing)
        tool(
          tip: _micOn ? 'Mute microphone' : 'Unmute microphone',
          icon: _micOn ? Icons.mic : Icons.mic_off,
          onTap: _toggleMic,
        ),
    ];
    if (_received == null && tools.isEmpty) return null;
    return Row(
      children: [
        if (_received != null)
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: HostGiftsPill(summary: _received!, onTap: _openReceived),
            ),
          ),
        const Spacer(),
        if (tools.isNotEmpty)
          Glass(
            radius: 21,
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: tools),
          ),
      ],
    );
  }

  /// Who's LIVE, the top gifters and the way out.
  Widget _header() {
    final room = widget.room;
    final top = _stage?.topGifters ?? const [];
    return Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Glass(
              radius: 23,
              height: 46,
              padding: const EdgeInsets.fromLTRB(5, 0, 16, 0),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Avatar(
                    url: room.host.avatarUrl,
                    name: room.host.displayName,
                    size: 36,
                  ),
                  const SizedBox(width: 9),
                  Flexible(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          room.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            height: 1.2,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '@${room.host.username} · ${formatCount(_stage?.viewerCount ?? room.viewerCount)} watching',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            height: 1.2,
                            color: Color(0xD9FFFFFF),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (top.isNotEmpty) ...[
          const SizedBox(width: 8),
          TopGiftersPill(top: top, me: _myUsername, onTap: _openRanking),
        ],
        const SizedBox(width: 8),
        GlassButton(
          key: const Key('leave_live_button'),
          label: widget.isHost ? 'End LIVE' : 'Leave',
          size: 46,
          onTap: _leave,
          child: const Icon(Icons.close, size: 22, color: Colors.white),
        ),
      ],
    );
  }

  /// Over the message box: Fan Club, joining the stage, Share and Report.
  Widget _actions() {
    final club = _stage?.fanClub;
    return Glass(
      radius: 22,
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (club != null &&
                (widget.room.giftsEnabled || club.level != null))
              FanClubPill(
                club: club,
                isHost: widget.isHost,
                onTap: _openFanClub,
              ),
            ?_stageAction(),
            _action('Share', 'Share this LIVE', _share, key: 'share_live'),
            if (!widget.isHost)
              _action(
                'Report',
                'Report this LIVE',
                () => showReportSheet(
                  context,
                  targetType: 'live',
                  targetId: widget.room.id,
                  title: 'Report LIVE',
                ),
                key: 'report_live_button',
              ),
          ],
        ),
      ),
    );
  }

  Widget _action(
    String text,
    String tip,
    VoidCallback onTap, {
    required String key,
    int badge = 0,
  }) => Tooltip(
    message: tip,
    child: InkWell(
      key: Key(key),
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 12),
        child: Badge(
          isLabelVisible: badge > 0,
          label: Text('$badge'),
          offset: const Offset(10, -8),
          child: Text(
            text,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
          ),
        ),
      ),
    ),
  );

  Future<void> _sendMessage() async {
    final text = _message.text.trim();
    if (text.isEmpty) return;
    _message.clear();
    try {
      await _api.sendLiveChat(widget.room.id, text);
      _fetchChat();
    } on ApiException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _openGifts() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF161616),
      builder: (_) =>
          _GiftSheet(api: _api, liveId: widget.room.id, onSent: _fetchChat),
    );
  }

  Future<void> _leave() async {
    if (widget.isHost) {
      final end = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('End your LIVE?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Keep going'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('End LIVE'),
            ),
          ],
        ),
      );
      if (end != true) return;
      try {
        await _api.endLive(widget.room.id);
      } catch (_) {}
      _ended = true;
    }
    if (mounted) Navigator.of(context).pop();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  // ---- Event rooms (FLIQ EVENTVERSE) ----

  Future<void> _loadEvent() async {
    EventRoomContext? event;
    try {
      event = await _api.eventForLive(widget.room.id);
    } catch (_) {
      return; // not an event room, or the server can't say
    }
    if (!mounted || event == null) return;
    setState(() => _event = event);
    final e = event;
    void ping() => _api.eventPresence(e.code, e.roomId).ignore();
    ping();
    _presence = Timer.periodic(const Duration(seconds: 30), (_) => ping());
  }

  void _openEventInteract() {
    final e = _event;
    if (e == null) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: FliqColors.surface,
      builder: (_) => EventInteractSheet(code: e.code, roomId: e.roomId),
    );
  }

  Future<void> _switchRoom(String liveStreamId) async {
    try {
      final room = await _api.liveRoomById(liveStreamId);
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => LiveRoomScreen(room: room, isHost: false),
        ),
      );
    } on ApiException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast("Couldn't open that room.");
    }
  }

  /// Rooms, cameras and Polls & Q&A, under the header.
  Widget _eventBar(EventRoomContext e) {
    final others = e.rooms.where((r) => r.id != e.roomId && r.live).toList();
    Widget chip({
      required Key key,
      required String label,
      required VoidCallback onTap,
      bool selected = false,
      IconData? icon,
    }) {
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: GestureDetector(
          key: key,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: selected ? FliqColors.fill : Colors.black54,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 14),
                  const SizedBox(width: 4),
                ],
                Text(label, style: const TextStyle(fontSize: 12)),
              ],
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: 34,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        children: [
          chip(
            key: const Key('event_room_interact'),
            label: 'Polls & Q&A',
            icon: Icons.how_to_vote_outlined,
            onTap: _openEventInteract,
          ),
          if (!_isAudio && e.cameras.length > 1)
            for (final c in e.cameras)
              chip(
                key: Key('event_camera_${c.uid}'),
                label: c.label,
                icon: Icons.videocam_outlined,
                selected: (_focusUid ?? -1) == c.uid,
                onTap: () => setState(
                  () => _focusUid = _focusUid == c.uid ? null : c.uid,
                ),
              ),
          for (final r in others)
            chip(
              key: Key('event_switch_${r.id}'),
              label: r.name,
              icon: Icons.meeting_room_outlined,
              onTap: () {
                final id = r.liveStreamId;
                if (id != null) _switchRoom(id);
              },
            ),
        ],
      ),
    );
  }

  // ---- Layout ----

  /// One person's camera, or their picture while it isn't showing.
  Widget _camera({
    required int uid,
    required FliqUser user,
    bool isMe = false,
  }) {
    final engine = _engine;
    final pass = _pass;
    if (engine != null && pass != null) {
      if (isMe && _sharing) return SharingCover(onStop: _stopSharing);
      if (isMe && _publishing) {
        return AgoraVideoView(
          controller: VideoViewController(
            rtcEngine: engine,
            canvas: const VideoCanvas(uid: 0),
          ),
        );
      }
      if (!isMe && _online.contains(uid)) {
        // A shared screen shows whole; a camera fills the space.
        final whole = showsWhole(_shapes[uid]);
        return AgoraVideoView(
          key: ValueKey('camera_${uid}_$whole'),
          controller: VideoViewController.remote(
            rtcEngine: engine,
            canvas: VideoCanvas(
              uid: uid,
              renderMode: whole
                  ? RenderModeType.renderModeFit
                  : RenderModeType.renderModeHidden,
            ),
            connection: RtcConnection(channelId: pass.channel),
          ),
        );
      }
    }
    return DecoratedBox(
      decoration: const BoxDecoration(gradient: _brandGradient),
      child: Center(
        child: Avatar(url: user.avatarUrl, name: user.displayName, size: 64),
      ),
    );
  }

  Widget _statusCover() {
    final label = switch (_video) {
      _VideoState.connecting => 'Connecting to the LIVE...',
      _VideoState.waitingForHost =>
        _isAudio
            ? 'Waiting for the host...'
            : "Waiting for the host's video...",
      _VideoState.unavailable => _videoError ?? 'Video unavailable',
      _VideoState.playing => '',
    };
    return DecoratedBox(
      decoration: const BoxDecoration(gradient: _brandGradient),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Avatar(
                url: widget.room.host.avatarUrl,
                name: widget.room.host.displayName,
                size: 96,
              ),
              const SizedBox(height: 16),
              Text(label, textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }

  /// Video rooms: the host alone fills the screen; with guests, everyone on
  /// stage shares a grid.
  Widget _videoStage() {
    final pass = _pass;
    if (pass == null || (_video != _VideoState.playing && !_publishing)) {
      return _statusCover();
    }
    final pk = _stage?.pk;
    if (pk != null && pk.status != 'invited') return _pkStage(pk);
    final seats = _stage?.seats ?? const <StageSeat>[];
    final myUid = pass.uid;
    final focus = _focusUid;
    if (focus != null) {
      final cams = _event?.cameras ?? const <EventCamera>[];
      final cam = cams.where((c) => c.uid == focus).firstOrNull;
      return _camera(
        uid: focus,
        user: cam?.user ?? widget.room.host,
        isMe: focus == myUid && _publishing,
      );
    }
    final host = _camera(
      uid: pass.hostUid,
      user: widget.room.host,
      isMe: widget.isHost,
    );
    if (seats.isEmpty) return host;
    final tiles = <Widget>[
      _tile(child: host, user: widget.room.host, label: 'Host'),
      for (final s in seats)
        GestureDetector(
          onTap: () => _seatMenu(s),
          child: _tile(
            child: _camera(uid: s.uid, user: s.user, isMe: s.uid == myUid),
            user: s.user,
            muted: s.mutedByHost,
          ),
        ),
    ];
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(top: 56),
        child: GridView.count(
          crossAxisCount: 2,
          childAspectRatio: 3 / 4,
          mainAxisSpacing: 2,
          crossAxisSpacing: 2,
          physics: const NeverScrollableScrollPhysics(),
          children: tiles,
        ),
      ),
    );
  }

  Widget _tile({
    required Widget child,
    required FliqUser user,
    String? label,
    bool muted = false,
  }) {
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        Positioned(
          left: 6,
          bottom: 6,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.black54,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (muted) const Icon(Icons.mic_off, size: 12),
                Text(
                  label ?? '@${user.username}',
                  style: const TextStyle(fontSize: 11),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Audio rooms: the host at the top and a row of seats, with a glowing
  /// ring around whoever is talking.
  Widget _audioStage() {
    final pass = _pass;
    final stage = _stage;
    final seats = stage?.seats ?? const <StageSeat>[];
    final maxSeats = stage?.maxGuests ?? 8;
    bool talking(int uid) =>
        (_volumes[pass != null && uid == pass.uid ? 0 : uid] ?? 0) > 20;
    return DecoratedBox(
      decoration: const BoxDecoration(gradient: _brandGradient),
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.only(top: 76 + _rowSpace),
          child: Column(
            children: [
              _Seat(
                user: widget.room.host,
                label: 'Host',
                talking: pass != null && talking(pass.hostUid),
                size: 88,
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 16,
                runSpacing: 16,
                alignment: WrapAlignment.center,
                children: [
                  for (var i = 0; i < maxSeats; i++)
                    if (i < seats.length)
                      GestureDetector(
                        onTap: () => _seatMenu(seats[i]),
                        child: _Seat(
                          user: seats[i].user,
                          talking: talking(seats[i].uid),
                          muted: seats[i].mutedByHost,
                        ),
                      )
                    else
                      _EmptySeat(
                        onTap: widget.isHost || !widget.room.guestsEnabled
                            ? null
                            : (_stage?.myStatus == 'none'
                                  ? _stageButton
                                  : null),
                      ),
                ],
              ),
              if (_video == _VideoState.unavailable || pass == null) ...[
                const SizedBox(height: 24),
                Text(
                  _videoError ??
                      (_video == _VideoState.connecting ? 'Connecting...' : ''),
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget? _stageAction() {
    if (widget.isHost) {
      if (!widget.room.guestsEnabled) return null;
      return _action(
        'Requests',
        'Requests to join',
        _openRequests,
        key: 'stage_requests_button',
        badge: _stage?.requests.length ?? 0,
      );
    }
    if (!widget.room.guestsEnabled || !widget.room.playsInApp) return null;
    final (String text, String tip) = switch (_stage?.myStatus ?? 'none') {
      'accepted' => ('Leave stage', 'Leave the stage'),
      'requested' => ('Waiting...', 'Waiting for the host. Tap to cancel'),
      'invited' => ('Accept invite', 'Accept the invite'),
      _ => ('Join LIVE', 'Ask to join the stage'),
    };
    return _action(text, tip, _stageButton, key: 'stage_button');
  }

  /// What people say, with the goal filling up beside it.
  Widget _chatAndGoal() {
    final stage = _stage;
    final goal =
        stage != null &&
            widget.room.giftsEnabled &&
            (stage.goal != null || widget.isHost)
        ? LiveGoalTube(goal: stage.goal, onTap: _openGoal)
        : null;
    return LayoutBuilder(
      builder: (context, box) => Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: SizedBox(
              height: box.maxHeight.clamp(0, 230),
              child: ListView.builder(
                controller: _chatScroll,
                padding: EdgeInsets.zero,
                itemCount: _chat.length,
                itemBuilder: (_, i) => _ChatLine(event: _chat[i]),
              ),
            ),
          ),
          // Makes way for the keyboard on short phones.
          if (goal != null && box.maxHeight >= 130) ...[
            const SizedBox(width: 12),
            if (stage?.goal == null)
              goal
            else
              SizedBox(height: box.maxHeight.clamp(0, 250), child: goal),
          ],
        ],
      ),
    );
  }

  /// The message box, a heart and the gift button.
  Widget _inputRow() {
    final room = widget.room;
    const size = 54.0;
    return Row(
      children: [
        Expanded(
          child: Glass(
            radius: size / 2,
            height: size,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Center(
              child: TextField(
                controller: _message,
                maxLength: 300,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _sendMessage(),
                decoration: InputDecoration(
                  counterText: '',
                  hintText: room.commentsOn
                      ? 'Say something...'
                      : 'Comments are off',
                  hintStyle: const TextStyle(color: Color(0xCCFFFFFF)),
                  enabled: room.commentsOn || widget.isHost,
                  filled: false,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                ),
              ),
            ),
          ),
        ),
        if (!widget.isHost) ...[
          const SizedBox(width: 9),
          GlassButton(
            label: 'Send a heart',
            size: size,
            onTap: () => _api.sendLiveReaction(room.id, '❤️').ignore(),
            child: const FliqIcon(FliqGlyph.heart, size: 24),
          ),
        ],
        if (!widget.isHost && room.giftsEnabled) ...[
          const SizedBox(width: 9),
          Tooltip(
            message: 'Send a gift',
            excludeFromSemantics: true,
            child: Semantics(
              button: true,
              label: 'Send a gift',
              child: PressScale(
                key: const Key('open_gifts_button'),
                onTap: _openGifts,
                child: Container(
                  width: size,
                  height: size,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFFFFD35C), Color(0xFFFF8A3D)],
                    ),
                    boxShadow: [
                      BoxShadow(color: Color(0x80FF8A3D), blurRadius: 18),
                    ],
                  ),
                  child: const FliqIcon(
                    FliqGlyph.gift,
                    size: 26,
                    color: Colors.black,
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final hostRow = _hostRow();
    _syncPip();
    // In the small window only the video shows.
    final small = Pip.instance.active.value;
    return PopScope(
      canPop: !widget.isHost,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        resizeToAvoidBottomInset: true,
        body: Stack(
          fit: StackFit.expand,
          children: [
            _isAudio ? _audioStage() : _videoStage(),
            if (!small) GiftFxLayer(controller: _gifts),
            if (!small)
              SafeArea(
                minimum: const EdgeInsets.only(bottom: 10),
                child: BackdropGroup(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 8),
                        _header(),
                        const SizedBox(height: 8),
                        if (hostRow != null) ...[
                          hostRow,
                          const SizedBox(height: 8),
                        ],
                        if (_event != null) _eventBar(_event!),
                        if (_stage?.pk != null) _pkBar(_stage!.pk!),
                        Expanded(child: _chatAndGoal()),
                        const SizedBox(height: 10),
                        _actions(),
                        const SizedBox(height: 10),
                        _inputRow(),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Seat extends StatelessWidget {
  const _Seat({
    required this.user,
    this.label,
    this.talking = false,
    this.muted = false,
    this.size = 64,
  });
  final FliqUser user;
  final String? label;
  final bool talking;
  final bool muted;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size + 16,
      child: Column(
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: talking ? const Color(0xFF4ADE80) : Colors.transparent,
                width: 3,
              ),
            ),
            child: Stack(
              children: [
                Avatar(url: user.avatarUrl, name: user.displayName, size: size),
                if (muted)
                  const Positioned(
                    right: 0,
                    bottom: 0,
                    child: CircleAvatar(
                      radius: 10,
                      backgroundColor: Colors.black87,
                      child: Icon(Icons.mic_off, size: 12),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label ?? user.displayName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _EmptySeat extends StatelessWidget {
  const _EmptySeat({this.onTap});
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 80,
      child: Column(
        children: [
          InkWell(
            onTap: onTap,
            customBorder: const CircleBorder(),
            child: Container(
              width: 70,
              height: 70,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white12,
              ),
              child: Icon(
                onTap == null ? Icons.event_seat : Icons.add,
                color: Colors.white54,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            onTap == null ? 'Empty' : 'Ask to join',
            style: const TextStyle(fontSize: 12, color: Colors.white54),
          ),
        ],
      ),
    );
  }
}

/// Host: people asking to join the stage.
class _RequestsSheet extends StatefulWidget {
  const _RequestsSheet({
    required this.api,
    required this.liveId,
    required this.load,
    required this.onChanged,
  });
  final FliqApi api;
  final String liveId;
  final Future<List<FliqUser>> Function() load;
  final VoidCallback onChanged;

  @override
  State<_RequestsSheet> createState() => _RequestsSheetState();
}

class _RequestsSheetState extends State<_RequestsSheet> {
  List<FliqUser>? _requests;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final r = await widget.load();
      if (mounted) setState(() => _requests = r);
    } catch (_) {
      if (mounted) setState(() => _requests = const []);
    }
  }

  Future<void> _answer(FliqUser u, bool accept) async {
    try {
      if (accept) {
        await widget.api.acceptGuest(widget.liveId, u.username);
      } else {
        await widget.api.removeGuest(widget.liveId, u.username);
      }
      widget.onChanged();
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final requests = _requests;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text(
                'Asking to join the stage',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            if (requests == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: CircularProgressIndicator(),
              )
            else if (requests.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text('No requests right now.'),
              )
            else
              for (final u in requests)
                ListTile(
                  leading: Avatar(url: u.avatarUrl, name: u.displayName),
                  title: Text(u.displayName),
                  subtitle: Text('@${u.username}'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Decline',
                        onPressed: () => _answer(u, false),
                        icon: const Icon(Icons.close),
                      ),
                      IconButton.filled(
                        tooltip: 'Let them on stage',
                        onPressed: () => _answer(u, true),
                        icon: const Icon(Icons.check),
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class _VideoProblem implements Exception {
  const _VideoProblem(this.message);
  final String message;
}

class _ChatLine extends StatelessWidget {
  const _ChatLine({required this.event});
  final LiveChatEvent event;

  @override
  Widget build(BuildContext context) {
    final e = event;
    final (String body, Color color) = switch (e.type) {
      'join' => (
        'joined',
        // Fan Club members stand out as they come in.
        e.fanLevel == null ? Colors.white60 : const Color(0xFFF9A8D4),
      ),
      'fan' => (e.text ?? '', const Color(0xFFF9A8D4)),
      'goal' => (e.text ?? '', const Color(0xFFFFD54F)),
      'gift' => (
        'sent ${e.giftEmoji ?? ''} ${e.giftName ?? 'a gift'}${e.quantity > 1 ? ' x${e.quantity}' : ''}',
        const Color(0xFFFFD54F),
      ),
      _ => (e.text ?? '', Colors.white),
    };
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Glass(
          radius: 20,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Text.rich(
            TextSpan(
              children: [
                if (e.fanLevel != null)
                  WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: FanBadge(level: e.fanLevel!, name: e.fanClub),
                    ),
                  ),
                TextSpan(
                  text: '${e.username}  ',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                TextSpan(
                  text: body,
                  style: TextStyle(color: color),
                ),
                if (e.type == 'gift' && (e.giftCoins ?? 0) > 0)
                  WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: CoinAmount(e.giftCoins!),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Pick a gift and send it. Coins are taken by the server, never here.
class _GiftSheet extends StatefulWidget {
  const _GiftSheet({
    required this.api,
    required this.liveId,
    required this.onSent,
  });
  final FliqApi api;
  final String liveId;
  final VoidCallback onSent;

  @override
  State<_GiftSheet> createState() => _GiftSheetState();
}

class _GiftSheetState extends State<_GiftSheet> {
  List<GiftItem>? _gifts;
  int? _coins;
  String? _sending;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        widget.api.gifts(),
        widget.api.wallet(),
      ]);
      if (!mounted) return;
      setState(() {
        _gifts = results[0] as List<GiftItem>;
        _coins = (results[1] as WalletBalance).coins;
      });
    } catch (_) {
      if (mounted) setState(() => _gifts = const []);
    }
  }

  Future<void> _send(GiftItem gift) async {
    if (_sending != null) return;
    setState(() => _sending = gift.id);
    final messenger = ScaffoldMessenger.of(context);
    // Out of the way at once, so the sender sees their own gift play.
    if (gift.fillsScreen) Navigator.of(context).pop();
    try {
      await widget.api.sendGiftOnce(widget.liveId, gift.id);
      widget.onSent();
      if (!mounted) return;
      setState(() => _coins = (_coins ?? 0) - gift.coinCost);
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _sending = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final gifts = _gifts;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  'Send a gift',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                const Icon(
                  Icons.monetization_on,
                  size: 16,
                  color: Color(0xFFFFD54F),
                ),
                const SizedBox(width: 4),
                Text(_coins == null ? '...' : formatCount(_coins!)),
              ],
            ),
            const SizedBox(height: 12),
            if (gifts == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else
              GridView.count(
                crossAxisCount: 4,
                shrinkWrap: true,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                children: [
                  for (final g in gifts)
                    InkWell(
                      onTap: () => _send(g),
                      borderRadius: BorderRadius.circular(12),
                      child: Ink(
                        decoration: BoxDecoration(
                          color: Colors.white10,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _sending == g.id
                                ? const SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Text(
                                    g.emoji,
                                    style: const TextStyle(fontSize: 26),
                                  ),
                            const SizedBox(height: 4),
                            Text(g.name, style: const TextStyle(fontSize: 11)),
                            Text(
                              '${g.coinCost}',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFFFFD54F),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            const SizedBox(height: 8),
            const Text(
              'Buying coins in the app is coming soon.',
              style: TextStyle(fontSize: 12, color: Colors.white60),
            ),
          ],
        ),
      ),
    );
  }
}

/// Host: pick someone to battle and how long.
class _ChallengeSheet extends StatefulWidget {
  const _ChallengeSheet({required this.api});
  final FliqApi api;

  @override
  State<_ChallengeSheet> createState() => _ChallengeSheetState();
}

class _ChallengeSheetState extends State<_ChallengeSheet> {
  List<PkCandidate>? _rooms;
  String? _error;
  int _seconds = 300;

  @override
  void initState() {
    super.initState();
    widget.api
        .pkCandidates()
        .then((r) {
          if (mounted) setState(() => _rooms = r);
        })
        .catchError((Object e) {
          if (mounted) {
            setState(() {
              _rooms = const [];
              _error = e is ApiException ? e.message : null;
            });
          }
        });
  }

  @override
  Widget build(BuildContext context) {
    final rooms = _rooms;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text(
                'Start a PK battle',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                'Gifts in each room count as points. Most points wins.',
              ),
            ),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 180, label: Text('3 min')),
                ButtonSegment(value: 300, label: Text('5 min')),
                ButtonSegment(value: 600, label: Text('10 min')),
              ],
              selected: {_seconds},
              onSelectionChanged: (v) => setState(() => _seconds = v.first),
            ),
            const SizedBox(height: 8),
            if (rooms == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: CircularProgressIndicator(),
              )
            else if (rooms.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _error ?? 'No other hosts are free for a PK right now.',
                ),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final r in rooms)
                      ListTile(
                        leading: Avatar(
                          url: r.host.avatarUrl,
                          name: r.host.displayName,
                        ),
                        title: Text('@${r.host.username}'),
                        subtitle: Text(
                          '${r.title} · ${formatCount(r.viewerCount)} watching',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: FilledButton(
                          onPressed: () => Navigator.pop(context, (
                            roomId: r.roomId,
                            seconds: _seconds,
                          )),
                          child: const Text('Challenge'),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
