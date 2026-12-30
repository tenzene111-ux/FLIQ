import 'dart:math' as math;
import 'dart:typed_data';

/// Cuts this phone's microphone sound into short pieces of speech for
/// translation (FLIQ VOICE BRIDGE). It listens for a pause after talking, or
/// stops a piece at [maxSeconds], so subtitles keep up with the conversation.
/// Silence is never sent.
///
/// Feed it 16-bit mono PCM at [sampleRate]; it calls [onSpeech] with a WAV.
class SpeechChunker {
  SpeechChunker({
    required this.onSpeech,
    this.sampleRate = 16000,
    this.maxSeconds = 6,
    this.minSpeechSeconds = 0.4,
    this.pauseSeconds = 0.6,
    this.threshold = 500,
  });

  final void Function(Uint8List wav) onSpeech;
  final int sampleRate;
  final double maxSeconds;
  final double minSpeechSeconds;
  final double pauseSeconds;

  /// Loudness (RMS of 16-bit samples) that counts as talking.
  final double threshold;

  final _buffer = BytesBuilder(copy: false);
  int _samples = 0;
  int _speechSamples = 0;
  int _quietSamples = 0;
  bool _talking = false;

  /// Adds the next frame of sound (any length).
  void add(Uint8List pcm) {
    if (pcm.lengthInBytes < 2) return;
    final data = ByteData.sublistView(pcm);
    final n = pcm.lengthInBytes ~/ 2;
    double sum = 0;
    for (var i = 0; i < n; i++) {
      final v = data.getInt16(i * 2, Endian.little).toDouble();
      sum += v * v;
    }
    final loud = math.sqrt(sum / n) >= threshold;

    if (!_talking) {
      if (!loud) return; // waiting for someone to talk
      _talking = true;
    }
    _buffer.add(pcm);
    _samples += n;
    if (loud) {
      _speechSamples += n;
      _quietSamples = 0;
    } else {
      _quietSamples += n;
    }
    if (_quietSamples >= pauseSeconds * sampleRate ||
        _samples >= maxSeconds * sampleRate) {
      flush();
    }
  }

  /// Sends what's waiting (if it's real speech) and starts again.
  void flush() {
    final bytes = _buffer.takeBytes();
    final speech = _speechSamples;
    _samples = 0;
    _speechSamples = 0;
    _quietSamples = 0;
    _talking = false;
    if (speech >= minSpeechSeconds * sampleRate) {
      onSpeech(wavFromPcm16(bytes, sampleRate: sampleRate));
    }
  }

  /// Drops anything waiting (muted, or translation turned off).
  void reset() {
    _buffer.clear();
    _samples = 0;
    _speechSamples = 0;
    _quietSamples = 0;
    _talking = false;
  }
}

/// Wraps 16-bit mono PCM in a WAV header.
Uint8List wavFromPcm16(Uint8List pcm, {int sampleRate = 16000}) {
  final h = ByteData(44);
  void ascii(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      h.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  h.setUint32(4, 36 + pcm.lengthInBytes, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  h.setUint32(16, 16, Endian.little);
  h.setUint16(20, 1, Endian.little); // PCM
  h.setUint16(22, 1, Endian.little); // mono
  h.setUint32(24, sampleRate, Endian.little);
  h.setUint32(28, sampleRate * 2, Endian.little);
  h.setUint16(32, 2, Endian.little);
  h.setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  h.setUint32(40, pcm.lengthInBytes, Endian.little);
  return (BytesBuilder(copy: false)
        ..add(h.buffer.asUint8List())
        ..add(pcm))
      .takeBytes();
}
