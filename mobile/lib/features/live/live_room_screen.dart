import 'dart:async';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/live.dart';
import '../../core/networking/api_exception.dart';
import '../feed/format.dart';

/// One LIVE room. The host sends their camera; viewers watch it. Video goes
/// through Agora using a short-lived pass from the FLIQ server. Chat and
/// gifts go through the FLIQ server, which keeps every coin and diamond.
class LiveRoomScreen extends StatefulWidget {
  const LiveRoomScreen({super.key, required this.room, required this.isHost});

  final LiveRoom room;
  final bool isHost;

  @override
  State<LiveRoomScreen> createState() => _LiveRoomScreenState();
}

enum _VideoState { connecting, waitingForHost, playing, unavailable }

class _LiveRoomScreenState extends State<LiveRoomScreen> {
  late final FliqApi _api = context.read<FliqApi>();
  RtcEngine? _engine;
  RoomPass? _pass;
  int? _hostUidOnline;
  _VideoState _video = _VideoState.connecting;
  String? _videoError;
  bool _micOn = true;
  bool _ended = false;

  final List<LiveChatEvent> _chat = [];
  String? _lastEventId;
  Timer? _poll;
  final _message = TextEditingController();
  final _chatScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    if (!widget.isHost) _api.joinLive(widget.room.id).ignore();
    _startChat();
    if (widget.room.playsInApp) {
      _startVideo();
    } else {
      _video = _VideoState.unavailable;
      _videoError = 'This LIVE was started on the website. Watch it there; chat and gifts work here.';
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _message.dispose();
    _chatScroll.dispose();
    final engine = _engine;
    if (engine != null) {
      engine.leaveChannel().then((_) => engine.release()).ignore();
    }
    if (!widget.isHost && !_ended) _api.leaveLive(widget.room.id).ignore();
    super.dispose();
  }

  // ---- Video (Agora) ----

  Future<void> _startVideo() async {
    try {
      if (widget.isHost) {
        final granted = await [
          Permission.camera,
          Permission.microphone,
        ].request();
        if (granted.values.any((s) => !s.isGranted)) {
          throw const _VideoProblem(
            'FLIQ needs your camera and microphone to go LIVE.',
          );
        }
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
            if (uid == pass.hostUid && mounted) {
              setState(() {
                _hostUidOnline = uid;
                _video = _VideoState.playing;
              });
            }
          },
          onUserOffline: (_, uid, _) {
            if (uid == pass.hostUid && mounted) {
              setState(() {
                _hostUidOnline = null;
                _video = _VideoState.waitingForHost;
              });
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
      await engine.enableVideo();
      final role = pass.canSendVideo
          ? ClientRoleType.clientRoleBroadcaster
          : ClientRoleType.clientRoleAudience;
      await engine.setClientRole(role: role);
      if (pass.canSendVideo) await engine.startPreview();
      await engine.joinChannel(
        token: pass.token,
        channelId: pass.channel,
        uid: pass.uid,
        options: ChannelMediaOptions(
          clientRoleType: role,
          channelProfile: ChannelProfileType.channelProfileLiveBroadcasting,
          // Low-latency viewing (about a second) instead of ultra-low; it's cheaper per minute.
          audienceLatencyLevel:
              AudienceLatencyLevelType.audienceLatencyLevelLowLatency,
        ),
      );
      if (!mounted) {
        await engine.leaveChannel();
        await engine.release();
        return;
      }
      setState(() {
        _engine = engine;
        _pass = pass;
        if (!widget.isHost && _video == _VideoState.connecting) {
          _video = _VideoState.waitingForHost;
        }
      });
    } on _VideoProblem catch (e) {
      _showVideoError(e.message);
    } on ApiException catch (e) {
      _showVideoError(e.message);
    } catch (_) {
      _showVideoError("Couldn't connect to the LIVE video.");
    }
  }

  void _showVideoError(String message) {
    if (!mounted) return;
    setState(() {
      _video = _VideoState.unavailable;
      _videoError = message;
    });
  }

  Future<void> _toggleMic() async {
    final engine = _engine;
    if (engine == null) return;
    await engine.muteLocalAudioStream(_micOn);
    setState(() => _micOn = !_micOn);
  }

  // ---- Chat (FLIQ server) ----

  void _startChat() {
    _fetchChat();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _fetchChat());
  }

  Future<void> _fetchChat() async {
    try {
      final events = await _api.liveChat(widget.room.id, since: _lastEventId);
      if (!mounted || events.isEmpty) return;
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
    } catch (_) {
      // A missed poll is fine; the next one catches up.
    }
  }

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

  // ---- Layout ----

  Widget _videoView() {
    final engine = _engine;
    final pass = _pass;
    if (engine != null && pass != null) {
      if (widget.isHost) {
        return AgoraVideoView(
          controller: VideoViewController(
            rtcEngine: engine,
            canvas: const VideoCanvas(uid: 0),
          ),
        );
      }
      final hostUid = _hostUidOnline;
      if (hostUid != null) {
        return AgoraVideoView(
          controller: VideoViewController.remote(
            rtcEngine: engine,
            canvas: VideoCanvas(uid: hostUid),
            connection: RtcConnection(channelId: pass.channel),
          ),
        );
      }
    }
    final label = switch (_video) {
      _VideoState.connecting => 'Connecting to the LIVE...',
      _VideoState.waitingForHost => "Waiting for the host's video...",
      _VideoState.unavailable => _videoError ?? 'Video unavailable',
      _VideoState.playing => '',
    };
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFFFE2C55), Color(0xFF7C3AED)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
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

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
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
            _videoView(),
            SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(
                      children: [
                        Avatar(
                          url: room.host.avatarUrl,
                          name: room.host.displayName,
                          size: 36,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                room.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                '@${room.host.username}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Colors.white70,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (widget.isHost && _engine != null) ...[
                          IconButton(
                            tooltip: 'Flip camera',
                            onPressed: () => _engine?.switchCamera(),
                            icon: const Icon(Icons.cameraswitch),
                          ),
                          IconButton(
                            tooltip: _micOn
                                ? 'Mute microphone'
                                : 'Unmute microphone',
                            onPressed: _toggleMic,
                            icon: Icon(_micOn ? Icons.mic : Icons.mic_off),
                          ),
                        ],
                        IconButton(
                          key: const Key('leave_live_button'),
                          tooltip: widget.isHost ? 'End LIVE' : 'Leave',
                          onPressed: _leave,
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  SizedBox(
                    height: 220,
                    child: ShaderMask(
                      shaderCallback: (r) => const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Colors.white],
                        stops: [0, 0.2],
                      ).createShader(r),
                      blendMode: BlendMode.dstIn,
                      child: ListView.builder(
                        controller: _chatScroll,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        itemCount: _chat.length,
                        itemBuilder: (_, i) => _ChatLine(event: _chat[i]),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                    child: Row(
                      children: [
                        Expanded(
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
                              enabled: room.commentsOn || widget.isHost,
                              filled: true,
                              fillColor: Colors.black45,
                              isDense: true,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(24),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                        ),
                        if (!widget.isHost && room.giftsEnabled) ...[
                          const SizedBox(width: 8),
                          IconButton.filled(
                            key: const Key('open_gifts_button'),
                            tooltip: 'Send a gift',
                            onPressed: _openGifts,
                            icon: const Icon(Icons.card_giftcard),
                          ),
                        ],
                        if (!widget.isHost) ...[
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: 'Send a heart',
                            onPressed: () =>
                                _api.sendLiveReaction(room.id, '❤️').ignore(),
                            icon: const Icon(
                              Icons.favorite,
                              color: Color(0xFFFE2C55),
                            ),
                          ),
                        ],
                      ],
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
      'join' => ('joined', Colors.white60),
      'gift' => (
        'sent ${e.giftEmoji ?? ''} ${e.giftName ?? 'a gift'}${e.quantity > 1 ? ' x${e.quantity}' : ''}',
        const Color(0xFFFFD54F),
      ),
      _ => (e.text ?? '', Colors.white),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '${e.username}  ',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: Colors.white70,
              ),
            ),
            TextSpan(
              text: body,
              style: TextStyle(color: color),
            ),
          ],
        ),
        style: const TextStyle(shadows: [Shadow(blurRadius: 4)]),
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
    final requestId = FliqApi.newRequestId();
    try {
      try {
        await widget.api.sendGift(widget.liveId, gift.id, requestId);
      } on ApiException catch (e) {
        // Lost connection: try once more with the same id, so it's never charged twice.
        if (e.statusCode != 0) rethrow;
        await widget.api.sendGift(widget.liveId, gift.id, requestId);
      }
      widget.onSent();
      if (mounted) setState(() => _coins = (_coins ?? 0) - gift.coinCost);
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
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
