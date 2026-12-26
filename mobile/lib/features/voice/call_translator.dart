import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/voice_api.dart';
import '../../core/models/voice.dart';
import '../../core/networking/api_exception.dart';
import '../../core/realtime/live_updates.dart';
import '../calls/call_screen.dart' show CallEngine;
import 'speech_chunker.dart';
import 'voice_player.dart';

/// Runs FLIQ VOICE BRIDGE for one call: who chose what, the subtitles, this
/// phone's speech going out (only when both people agreed) and the
/// translated AI voice coming in.
class CallTranslator extends ChangeNotifier {
  CallTranslator({
    required this.api,
    required this.callId,
    required this.myId,
    required this.player,
    Stream<LiveSignal>? signals,
    this.pollEvery = const Duration(seconds: 4),
  }) {
    _chunker = SpeechChunker(onSpeech: _send);
    _signals = signals?.listen(_onSignal);
  }

  final FliqApi api;
  final String callId;
  final String myId;
  final VoicePlayer player;
  final Duration pollEvery;

  late final SpeechChunker _chunker;
  StreamSubscription<LiveSignal>? _signals;
  Timer? _poll;
  CallEngine? _engine;
  bool _callLive = false;
  bool _muted = false;
  bool _micOn = false;
  bool _disposed = false;

  CallTranslationState? state;
  final List<CallCaption> captions = [];

  /// Shown while a translated AI voice plays.
  String? playing;
  String? problem;

  int _sending = 0;
  final _voiceQueue = <CallCaption>[];
  bool _speaking = false;

  bool get subtitlesOn => state?.subtitlesOn ?? false;
  bool get sharing => state?.sharingVoice ?? false;
  bool get micOn => _micOn;

  /// The other person asked for subtitles, but this phone isn't sharing.
  bool get theyAsk => (state?.theyWantSubtitles ?? false) && !sharing;

  Future<void> load() async {
    try {
      state = await api.callTranslation(callId);
      final old = await api.callCaptions(callId);
      for (final c in old) {
        _add(c, speak: false);
      }
    } catch (_) {}
    _sync();
  }

  /// Changes this person's choices. Throws [ApiException] (402 no coins,
  /// 503 AI unavailable) for the screen to explain.
  Future<void> update(Map<String, Object?> changes) async {
    state = await api.callTranslationUpdate(callId, changes, before: state);
    problem = null;
    _sync();
  }

  /// The call screen tells this about the call: connected, muted.
  void attach(CallEngine? engine, {required bool live, required bool muted}) {
    _engine = engine;
    _callLive = live;
    _muted = muted;
    _sync();
  }

  void _sync() {
    if (_disposed) return;
    final s = state;
    final send = _callLive && !_muted && (s?.shouldSendSpeech ?? false);
    if (send != _micOn) {
      _micOn = send;
      if (send) {
        _engine?.listenToMic(_chunker.add);
      } else {
        _engine?.listenToMic(null);
        _chunker.reset();
      }
    }
    final watch = _callLive && (subtitlesOn || send);
    if (watch && _poll == null) {
      _poll = Timer.periodic(pollEvery, (_) => _refreshCaptions());
    } else if (!watch) {
      _poll?.cancel();
      _poll = null;
    }
    notifyListeners();
  }

  Future<void> _refreshCaptions() async {
    try {
      for (final c in await api.callCaptions(callId)) {
        _add(c);
      }
    } catch (_) {}
  }

  void _onSignal(LiveSignal s) {
    if (s.payload['callId'] != callId) return;
    if (s.event == 'call_caption' && s.payload['id'] is String) {
      _add(CallCaption.fromJson(s.payload));
    } else if (s.event == 'call_translation') {
      api
          .callTranslation(callId)
          .then((st) {
            state = st;
            _sync();
          })
          .catchError((_) {});
    }
  }

  void _add(CallCaption c, {bool speak = true}) {
    if (_disposed || captions.any((x) => x.id == c.id)) return;
    captions.add(c);
    captions.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    if (captions.length > 30) captions.removeAt(0);
    notifyListeners();
    final wantVoice = state?.mine?.audio ?? false;
    if (speak && wantVoice && c.listenerId == myId) {
      _voiceQueue.add(c);
      _speakNext();
    }
  }

  Future<void> _send(Uint8List wav) async {
    // Keep up with the talk: if the network is slow, skip a piece rather
    // than fall behind.
    if (_sending >= 2) return;
    _sending++;
    try {
      final c = await api.callSpeech(callId, wav);
      if (c != null) _add(c, speak: false);
    } on ApiException catch (e) {
      if (e.statusCode == 429 || e.statusCode == 503 || e.statusCode == 403) {
        problem = e.message;
        notifyListeners();
      }
    } catch (_) {
    } finally {
      _sending--;
    }
  }

  Future<void> _speakNext() async {
    if (_speaking || _voiceQueue.isEmpty || _disposed) return;
    _speaking = true;
    final c = _voiceQueue.removeAt(0);
    // Old lines are skipped: the voice should match what's being said now.
    if (DateTime.now().difference(c.createdAt).inSeconds < 20) {
      try {
        final (mp3, label) = await api.captionVoice(c.id);
        playing = label;
        notifyListeners();
        await _engine?.duckOther(true);
        await player.play(mp3);
      } catch (_) {
      } finally {
        await _engine?.duckOther(false);
        playing = null;
        if (!_disposed) notifyListeners();
      }
    }
    _speaking = false;
    _speakNext();
  }

  @override
  void dispose() {
    _disposed = true;
    _signals?.cancel();
    _poll?.cancel();
    if (_micOn) _engine?.listenToMic(null);
    player.stop();
    super.dispose();
  }
}
