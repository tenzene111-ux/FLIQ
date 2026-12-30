import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

/// Plays a translated AI voice (MP3). Tests swap in a fake through
/// `Provider<VoicePlayer>`.
abstract class VoicePlayer {
  /// Plays the sound; finishes when it has played out.
  Future<void> play(Uint8List mp3);
  Future<void> stop();
}

VoicePlayer voicePlayerOf(BuildContext context) {
  try {
    return Provider.of<VoicePlayer>(context, listen: false);
  } on ProviderNotFoundException {
    return FileVoicePlayer();
  }
}

class FileVoicePlayer implements VoicePlayer {
  VideoPlayerController? _c;
  int _n = 0;

  @override
  Future<void> play(Uint8List mp3) async {
    await stop();
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/fliq-voice-${_n++ % 4}.mp3');
    await file.writeAsBytes(mp3, flush: true);
    final c = VideoPlayerController.file(file);
    _c = c;
    await c.initialize();
    final done = Completer<void>();
    void watch() {
      final v = c.value;
      final ended =
          v.isCompleted ||
          (v.duration > Duration.zero &&
              v.position >= v.duration &&
              !v.isPlaying);
      if ((ended || v.hasError) && !done.isCompleted) done.complete();
    }

    c.addListener(watch);
    await c.play();
    await done.future.timeout(const Duration(seconds: 40), onTimeout: () {});
    c.removeListener(watch);
    if (identical(_c, c)) await stop();
  }

  @override
  Future<void> stop() async {
    final c = _c;
    _c = null;
    await c?.dispose();
  }
}
