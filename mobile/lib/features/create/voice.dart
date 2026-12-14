import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:record/record.dart';

/// A voice effect: an FFmpeg audio filter applied to the video's own sound
/// and to the voice-over (not to an added song).
class VoiceEffect {
  const VoiceEffect(this.id, this.label, this.ffmpeg);
  final String id;
  final String label;

  /// FFmpeg audio filter chain (44.1 kHz input), or null for none.
  final String? ffmpeg;
}

const voiceEffects = [
  VoiceEffect('none', 'None', null),
  // Higher / lower pitch at the same speed.
  VoiceEffect(
    'chipmunk',
    'Chipmunk',
    'asetrate=59535,aresample=44100,atempo=0.740741',
  ),
  VoiceEffect('deep', 'Deep', 'asetrate=33075,aresample=44100,atempo=1.333333'),
  VoiceEffect(
    'robot',
    'Robot',
    "afftfilt=real='hypot(re\\,im)*sin(0)':imag='hypot(re\\,im)*cos(0)'"
        ':win_size=512:overlap=0.75',
  ),
  VoiceEffect('echo', 'Echo', 'aecho=0.8:0.88:120:0.4'),
  VoiceEffect(
    'megaphone',
    'Megaphone',
    'highpass=f=500,lowpass=f=3200,volume=2.5,alimiter=limit=0.9',
  ),
  VoiceEffect('trickster', 'Trickster', 'vibrato=f=7:d=0.6'),
];

VoiceEffect voiceEffectById(String id) =>
    voiceEffects.firstWhere((e) => e.id == id, orElse: () => voiceEffects[0]);

/// Records the microphone to a file. Tests provide a fake through Provider.
abstract class VoiceRecorder {
  /// Starts recording AAC to [path]; false if the microphone isn't allowed.
  Future<bool> start(String path);

  /// Stops and returns the file path (null if nothing was recorded).
  Future<String?> stop();

  Future<void> dispose();
}

class MicRecorder implements VoiceRecorder {
  final _recorder = AudioRecorder();

  @override
  Future<bool> start(String path) async {
    if (!await _recorder.hasPermission()) return false;
    await _recorder.start(
      const RecordConfig(sampleRate: 44100, numChannels: 1),
      path: path,
    );
    return true;
  }

  @override
  Future<String?> stop() => _recorder.stop();

  @override
  Future<void> dispose() => _recorder.dispose();
}

/// A new recorder: the phone's microphone, or a fake one that tests provide.
VoiceRecorder voiceRecorderOf(BuildContext context) {
  try {
    return Provider.of<VoiceRecorder Function()>(context, listen: false)();
  } on ProviderNotFoundException {
    return MicRecorder();
  }
}
