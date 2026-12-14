import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:google_mlkit_selfie_segmentation/google_mlkit_selfie_segmentation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import 'edit_commands.dart';
import 'edit_draft.dart';

/// Smart tools: cut clips to the music's beat, green screen (swap the
/// background behind you), and voices for text-to-speech.

String _n(double v) => v.toStringAsFixed(3);

// ---- Beat sync ----

/// Decodes the first [seconds] of [sound] to raw mono 16-bit samples at
/// [rate] Hz, for [detectBeats].
List<String> pcmArgs(
  String sound,
  String out, {
  double seconds = 60,
  int rate = 8000,
}) => [
  '-i',
  sound,
  '-t',
  _n(seconds),
  '-vn',
  '-ac',
  '1',
  '-ar',
  '$rate',
  '-f',
  's16le',
  '-y',
  out,
];

/// Times (seconds) of the strong beats in [pcm]: where the loudness jumps
/// up much more than it has lately. Beats are at least [minGap] apart.
List<double> detectBeats(Int16List pcm, int rate, {double minGap = 0.3}) {
  const hop = 0.02; // 20 ms windows
  final size = math.max(1, (rate * hop).round());
  final frames = pcm.length ~/ size;
  if (frames < 3) return const [];
  final energy = List<double>.filled(frames, 0);
  for (var f = 0; f < frames; f++) {
    var sum = 0.0;
    for (var i = f * size; i < (f + 1) * size; i++) {
      final v = pcm[i] / 32768;
      sum += v * v;
    }
    energy[f] = math.sqrt(sum / size);
  }
  // How much louder each window is than the one before (onsets only).
  final flux = List<double>.filled(frames, 0);
  for (var f = 1; f < frames; f++) {
    flux[f] = math.max(0, energy[f] - energy[f - 1]);
  }
  final peak = flux.reduce(math.max);
  if (peak <= 0) return const [];
  const span = 25; // compare with the last half second
  final beats = <double>[];
  for (var f = 1; f < frames - 1; f++) {
    final from = math.max(0, f - span);
    var mean = 0.0;
    for (var k = from; k < f; k++) {
      mean += flux[k];
    }
    mean /= math.max(1, f - from);
    final v = flux[f];
    final isPeak = v >= flux[f - 1] && v > flux[f + 1];
    if (isPeak && v > mean * 1.8 && v > peak * 0.15) {
      final t = f * hop;
      if (beats.isEmpty || t - beats.last >= minGap) beats.add(t);
    }
  }
  return beats;
}

/// Cuts each clip so the changes from one clip to the next land on
/// [beats]. A clip keeps its start; only its end moves (it can't get longer
/// than it was). Each clip lasts at least [minLen] seconds.
List<RecordedClip> beatSyncClips(
  List<RecordedClip> clips,
  List<double> beats, {
  double minLen = 0.5,
}) {
  final out = <RecordedClip>[];
  var t = 0.0;
  for (var i = 0; i < clips.length; i++) {
    final c = clips[i];
    final room = (c.seconds - c.cutStart) / c.speed;
    final last = i == clips.length - 1;
    // The last beat this clip can reach, at least minLen away.
    double? at;
    for (final b in beats) {
      if (b < t + minLen) continue;
      if (b > t + room + 0.001) break;
      at = b;
      if (!last) {
        // Prefer about the clip's current length, not the furthest beat.
        if (b >= t + c.finalSeconds - 0.15) break;
      }
    }
    if (at == null || last) {
      out.add(c);
      t += c.finalSeconds;
      continue;
    }
    final length = at - t;
    out.add(c.copyWith(cutEnd: c.cutStart + length * c.speed));
    t = at;
  }
  return out;
}

// ---- Green screen ----

/// Background behind the creator in a green screen.
enum GreenBackground { photo, blur }

/// Frames for the person-finder: small JPEGs at [fps].
List<String> maskFramesArgs(String video, String pattern, {int fps = 15}) => [
  '-i',
  video,
  '-vf',
  'fps=$fps,scale=270:480',
  '-q:v',
  '4',
  '-y',
  pattern,
];

/// Puts the person from [video] (cut out with the mask PNGs in
/// [maskPattern], one per frame at [maskFps]) over [photo], or over a blurred
/// copy of the video when [photo] is null. Keeps the sound.
List<String> greenScreenArgs({
  required String video,
  required String maskPattern,
  required int maskFps,
  required String out,
  required String videoCodec,
  String? photo,
  int width = 720,
  int height = 1280,
}) {
  final fit =
      'scale=$width:$height:force_original_aspect_ratio=increase,'
      'crop=$width:$height,setsar=1';
  final inputs = [
    '-i',
    video,
    '-framerate',
    '$maskFps',
    '-i',
    maskPattern,
    if (photo != null) ...['-loop', '1', '-i', photo],
  ];
  final graph = [
    photo != null
        ? '[0:v]$fit,fps=30[gs_a]'
        : '[0:v]$fit,fps=30,split[gs_a][gs_b]',
    photo != null
        ? '[2:v]$fit,fps=30,format=yuv420p[gs_bg]'
        : '[gs_b]boxblur=20:2,format=yuv420p[gs_bg]',
    '[1:v]scale=$width:$height,format=gray,fps=30,boxblur=2:1[gs_m]',
    '[gs_a]format=rgba[gs_fg0]',
    '[gs_fg0][gs_m]alphamerge[gs_fg]',
    '[gs_bg][gs_fg]overlay=shortest=1:format=auto,format=yuv420p[gs_v]',
  ];
  return [
    ...inputs,
    '-filter_complex',
    graph.join(';'),
    '-map',
    '[gs_v]',
    '-map',
    '0:a?',
    ...encodeArgs(videoCodec, out, hd: width > 720),
  ];
}

/// Person-or-not confidences (0..1, row by row) as grey RGBA pixels:
/// white = person, black = background.
Uint8List maskPixels(List<double> confidences) {
  final out = Uint8List(confidences.length * 4);
  for (var i = 0; i < confidences.length; i++) {
    final v = (confidences[i].clamp(0.0, 1.0) * 255).round();
    out[i * 4] = v;
    out[i * 4 + 1] = v;
    out[i * 4 + 2] = v;
    out[i * 4 + 3] = 255;
  }
  return out;
}

/// Finds the person in a picture. Tests swap in a fake.
abstract class Segmenter {
  /// Writes a mask PNG for the image at [imagePath] to [maskPath]
  /// (white = person). Returns false if it couldn't.
  Future<bool> mask(String imagePath, String maskPath);
  Future<void> close();
}

Segmenter segmenterOf(BuildContext context) {
  try {
    return Provider.of<Segmenter Function()>(context, listen: false)();
  } catch (_) {
    return MlKitSegmenter();
  }
}

class MlKitSegmenter implements Segmenter {
  SelfieSegmenter? _segmenter;

  SelfieSegmenter get _s => _segmenter ??= SelfieSegmenter(
    mode: SegmenterMode.single,
    enableRawSizeMask: true,
  );

  @override
  Future<bool> mask(String imagePath, String maskPath) async {
    final m = await _s.processImage(InputImage.fromFilePath(imagePath));
    if (m == null || m.width <= 0 || m.height <= 0) return false;
    final pixels = maskPixels(m.confidences);
    final buffer = await ui.ImmutableBuffer.fromUint8List(pixels);
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: m.width,
      height: m.height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    final codec = await descriptor.instantiateCodec();
    final frame = await codec.getNextFrame();
    final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
    frame.image.dispose();
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
    if (png == null) return false;
    await File(maskPath).writeAsBytes(png.buffer.asUint8List());
    return true;
  }

  @override
  Future<void> close() async {
    await _segmenter?.close();
    _segmenter = null;
  }
}

// ---- Text-to-speech ----

/// Voices for text-to-speech (made by the website with OpenAI).
const ttsVoices = <(String, String)>[
  ('nova', 'Bright'),
  ('alloy', 'Calm'),
  ('echo', 'Deep'),
  ('shimmer', 'Soft'),
  ('fable', 'Storyteller'),
  ('onyx', 'Bold'),
];

/// Picks one photo from the gallery (a green screen background).
typedef PickPhoto = Future<String?> Function();

PickPhoto pickPhotoOf(BuildContext context) {
  try {
    return Provider.of<PickPhoto>(context, listen: false);
  } catch (_) {
    return () async =>
        (await ImagePicker().pickImage(source: ImageSource.gallery))?.path;
  }
}
