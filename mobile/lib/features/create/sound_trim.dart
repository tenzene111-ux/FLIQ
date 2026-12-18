import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../core/ui/fliq_theme.dart';
import 'create_tools.dart';
import 'media_tools.dart';
import 'smart_tools.dart' show pcmArgs;

/// The part of a sound that's used: [length] seconds from [start].
class SoundCut {
  const SoundCut(this.start, this.length);
  final double start;
  final double length;
}

/// How loud a sound is over time, as [bars] values from 0 to 1 (the
/// loudest moment in each slice), for drawing its waveform.
List<double> waveformBars(Int16List pcm, int bars) {
  if (bars <= 0) return const [];
  if (pcm.isEmpty) return List.filled(bars, 0);
  final out = List<double>.filled(bars, 0);
  final per = pcm.length / bars;
  var loudest = 1;
  for (var b = 0; b < bars; b++) {
    final from = (b * per).floor();
    final to = math.min(
      pcm.length,
      math.max(from + 1, ((b + 1) * per).floor()),
    );
    var peak = 0;
    for (var i = from; i < to; i++) {
      final v = pcm[i].abs();
      if (v > peak) peak = v;
    }
    out[b] = peak.toDouble();
    if (peak > loudest) loudest = peak;
  }
  return [for (final v in out) v / loudest];
}

/// Where the window starts after dragging it by [dx] pixels on a waveform
/// [width] pixels wide showing [total] seconds: kept inside the sound.
double dragStart(
  double start,
  double dx,
  double width,
  double total,
  double length,
) {
  if (width <= 0 || total <= length) return 0;
  final moved = start + dx / width * total;
  return moved.clamp(0, total - length).toDouble();
}

/// Reads a sound file's waveform with FFmpeg (300 samples a second is
/// plenty for drawing). Returns flat bars if it can't be read.
Future<List<double>> readWaveform(
  MediaTools tools,
  String path, {
  required double seconds,
  int bars = 90,
}) async {
  try {
    final out = await tools.tempPath('pcm');
    final ok = await tools.run(
      (_) => pcmArgs(path, out, seconds: seconds.clamp(1, 600), rate: 300),
    );
    if (!ok) return List.filled(bars, 0.3);
    final bytes = await File(out).readAsBytes();
    final pcm = bytes.buffer.asInt16List(
      bytes.offsetInBytes,
      bytes.lengthInBytes ~/ 2,
    );
    return waveformBars(Int16List.fromList(pcm), bars);
  } catch (_) {
    return List.filled(bars, 0.3);
  }
}

String _clock(double s) {
  final t = s.round();
  return '${t ~/ 60}:${(t % 60).toString().padLeft(2, '0')}';
}

/// "Adjust sound", as in TikTok: the sound's waveform with a window as long
/// as the video; drag it to choose which part plays. The part plays on
/// repeat while you choose. With [lengths] (uploading a sound), you also pick
/// how long the part is. Returns the chosen part, or null if closed.
Future<SoundCut?> adjustSound(
  BuildContext context, {
  required String path,
  required double soundSeconds,
  required double length,
  double start = 0,
  List<double> lengths = const [],
  String title = 'Adjust sound',
}) {
  return showFliqSheet<SoundCut>(
    context,
    title: title,
    builder: (_) => _SoundTrim(
      path: path,
      total: soundSeconds,
      length: length,
      start: start,
      lengths: lengths,
      tools: mediaToolsOf(context),
    ),
  );
}

class _SoundTrim extends StatefulWidget {
  const _SoundTrim({
    required this.path,
    required this.total,
    required this.length,
    required this.start,
    required this.lengths,
    required this.tools,
  });

  final String path;
  final double total;
  final double length;
  final double start;
  final List<double> lengths;
  final MediaTools tools;

  @override
  State<_SoundTrim> createState() => _SoundTrimState();
}

class _SoundTrimState extends State<_SoundTrim> {
  late double _length = math.min(widget.length, widget.total);
  late double _start = widget.start
      .clamp(0, math.max(0, widget.total - _length))
      .toDouble();
  List<double>? _bars;
  VideoPlayerController? _player;
  Timer? _loop;
  double _at = 0;

  @override
  void initState() {
    super.initState();
    readWaveform(widget.tools, widget.path, seconds: widget.total).then((b) {
      if (mounted) setState(() => _bars = b);
    });
    _openPlayer();
  }

  Future<void> _openPlayer() async {
    try {
      final p = VideoPlayerController.file(File(widget.path));
      await p.initialize();
      if (!mounted) {
        await p.dispose();
        return;
      }
      _player = p;
      await _playPart();
      _loop = Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
    } catch (_) {
      // No preview (e.g. in tests); choosing still works.
    }
  }

  void _tick() {
    final p = _player;
    if (p == null || !mounted) return;
    final at = p.value.position.inMilliseconds / 1000;
    if (at >= _start + _length - 0.05 || at < _start - 0.5) {
      _playPart();
    } else {
      setState(() => _at = at);
    }
  }

  Future<void> _playPart() async {
    final p = _player;
    if (p == null) return;
    await p.seekTo(Duration(milliseconds: (_start * 1000).round()));
    await p.play();
  }

  @override
  void dispose() {
    _loop?.cancel();
    _player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fits = widget.total <= _length + 0.05;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            fits
                ? 'The whole sound fits. It repeats if your video is longer.'
                : 'Drag to choose which part of the sound plays.',
            style: const TextStyle(color: FliqColors.muted),
          ),
          const SizedBox(height: 12),
          if (widget.lengths.isNotEmpty) ...[
            Wrap(
              spacing: 8,
              children: [
                for (final l in widget.lengths)
                  if (l <= widget.total + 0.5 || l == widget.lengths.first)
                    ChoiceChip(
                      key: Key('sound_length_${l.round()}'),
                      label: Text('${l.round()}s'),
                      selected:
                          (_length - math.min(l, widget.total)).abs() < 0.5,
                      onSelected: (_) => setState(() {
                        _length = math.min(l, widget.total);
                        _start = _start
                            .clamp(0, math.max(0, widget.total - _length))
                            .toDouble();
                        _playPart();
                      }),
                    ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          LayoutBuilder(
            builder: (context, box) => GestureDetector(
              key: const Key('sound_waveform'),
              behavior: HitTestBehavior.opaque,
              onHorizontalDragUpdate: (e) => setState(() {
                _start = dragStart(
                  _start,
                  e.delta.dx,
                  box.maxWidth,
                  widget.total,
                  _length,
                );
              }),
              onHorizontalDragEnd: (_) => _playPart(),
              onTapUp: (e) => setState(() {
                // Tapping centres the window where you tapped.
                final centre = e.localPosition.dx / box.maxWidth * widget.total;
                _start = (centre - _length / 2)
                    .clamp(0, math.max(0, widget.total - _length))
                    .toDouble();
                _playPart();
              }),
              child: SizedBox(
                height: 72,
                child: CustomPaint(
                  painter: _WavePainter(
                    bars: _bars ?? List.filled(90, 0.25),
                    total: widget.total,
                    start: _start,
                    length: _length,
                    at: _at,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                '${_clock(_start)} – ${_clock(_start + _length)}',
                key: const Key('sound_trim_range'),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              Text(
                '${_length.round()}s of ${_clock(widget.total)}',
                style: const TextStyle(color: FliqColors.muted),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FilledButton(
            key: const Key('sound_trim_done'),
            style: FilledButton.styleFrom(backgroundColor: FliqColors.magenta),
            onPressed: () =>
                Navigator.of(context).pop(SoundCut(_start, _length)),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter({
    required this.bars,
    required this.total,
    required this.start,
    required this.length,
    required this.at,
  });

  final List<double> bars;
  final double total;
  final double start;
  final double length;
  final double at;

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty || total <= 0) return;
    final from = start / total * size.width;
    final to = math.min(size.width, (start + length) / total * size.width);
    final w = size.width / bars.length;
    final inside = Paint()..color = FliqColors.magenta;
    final outside = Paint()..color = Colors.white24;
    for (var i = 0; i < bars.length; i++) {
      final x = i * w + w / 2;
      final h = math.max(3.0, bars[i] * (size.height - 12));
      final r = Rect.fromCenter(
        center: Offset(x, size.height / 2),
        width: math.max(1.5, w * 0.6),
        height: h,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(r, const Radius.circular(2)),
        x >= from && x <= to ? inside : outside,
      );
    }
    final frame = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(from, 1, to, size.height - 1),
        const Radius.circular(8),
      ),
      frame,
    );
    if (at > start && at < start + length) {
      final x = at / total * size.width;
      canvas.drawLine(
        Offset(x, 4),
        Offset(x, size.height - 4),
        Paint()
          ..color = Colors.white
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      old.bars != bars ||
      old.start != start ||
      old.length != length ||
      old.at != at ||
      old.total != total;
}
