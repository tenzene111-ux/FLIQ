import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'edit_commands.dart';

/// Face filters (AR): stickers that follow the face while recording.
///
/// The camera finds the face on the phone (Google ML Kit), draws the sticker
/// live over the preview, and remembers where the face was. When a clip
/// stops, the sticker is burned into that clip with FFmpeg, moving along the
/// same path.

/// Where the face was at time [t] (seconds from the start of the clip).
/// Positions are fractions of the upright, un-mirrored camera picture.
/// [w] == 0 means no face was found.
class FacePoint {
  const FacePoint({
    required this.t,
    required this.cx,
    required this.cy,
    required this.w,
    required this.h,
  });
  const FacePoint.none(this.t) : cx = 0, cy = 0, w = 0, h = 0;

  final double t;
  final double cx;
  final double cy;
  final double w;
  final double h;

  bool get found => w > 0;
  double get top => cy - h / 2;
}

/// A sticker that sits on the face. It's drawn in a box [aspect] times as
/// tall as it is wide; the box is [widthScale] times the face's width, and
/// its centre is [anchorY] face-heights below the top of the face.
class ArSticker {
  const ArSticker(
    this.id,
    this.label,
    this.emoji, {
    this.widthScale = 1,
    this.aspect = 0.5,
    this.anchorY = 0.5,
    this.draw,
  });
  final String id;
  final String label;
  final String emoji;
  final double widthScale;
  final double aspect;
  final double anchorY;
  final void Function(Canvas canvas, Size size)? draw;

  bool get isNone => draw == null;

  /// Where the sticker goes for [face], as fractions of the picture:
  /// centre x, centre y and width.
  ({double x, double y, double w}) placeOn(FacePoint face) =>
      (x: face.cx, y: face.top + anchorY * face.h, w: face.w * widthScale);
}

// ---- The stickers (drawn here, so FLIQ owns the artwork) ----

void _glasses(Canvas c, Size s) {
  final lens = Paint()..color = const Color(0xF0101018);
  final shine = Paint()..color = const Color(0x55FFFFFF);
  final frame = Paint()
    ..color = const Color(0xFF000000)
    ..style = PaintingStyle.stroke
    ..strokeWidth = s.height * 0.06;
  final lw = s.width * 0.42, lh = s.height * 0.78;
  for (final x in [s.width * 0.03, s.width * 0.55]) {
    final r = RRect.fromRectAndRadius(
      Rect.fromLTWH(x, s.height * 0.12, lw, lh),
      Radius.circular(lh * 0.35),
    );
    c.drawRRect(r, lens);
    c.drawRRect(r, frame);
    c.drawOval(
      Rect.fromLTWH(x + lw * 0.15, s.height * 0.22, lw * 0.3, lh * 0.18),
      shine,
    );
  }
  c.drawLine(
    Offset(s.width * 0.45, s.height * 0.35),
    Offset(s.width * 0.55, s.height * 0.35),
    frame,
  );
}

void _crown(Canvas c, Size s) {
  final gold = Paint()
    ..shader = ui.Gradient.linear(Offset.zero, Offset(0, s.height), [
      const Color(0xFFFFE27A),
      const Color(0xFFE0A100),
    ]);
  final path = Path()
    ..moveTo(s.width * 0.05, s.height * 0.95)
    ..lineTo(s.width * 0.05, s.height * 0.3)
    ..lineTo(s.width * 0.28, s.height * 0.6)
    ..lineTo(s.width * 0.5, s.height * 0.08)
    ..lineTo(s.width * 0.72, s.height * 0.6)
    ..lineTo(s.width * 0.95, s.height * 0.3)
    ..lineTo(s.width * 0.95, s.height * 0.95)
    ..close();
  c.drawPath(path, gold);
  final gem = Paint()..color = const Color(0xFFE6007E);
  for (final x in [0.25, 0.5, 0.75]) {
    c.drawCircle(Offset(s.width * x, s.height * 0.8), s.height * 0.09, gem);
  }
}

void _ears(Canvas c, Size s, Color outer, Color inner, {bool tall = false}) {
  final o = Paint()..color = outer;
  final i = Paint()..color = inner;
  for (final left in [true, false]) {
    final x0 = left ? s.width * 0.05 : s.width * 0.65;
    final w = s.width * 0.3;
    final top = tall ? 0.0 : s.height * 0.15;
    final ear = Path()
      ..moveTo(x0, s.height)
      ..quadraticBezierTo(x0 + w * 0.5, top - s.height * 0.1, x0 + w, s.height)
      ..close();
    c.drawPath(ear, o);
    final inset = Path()
      ..moveTo(x0 + w * 0.22, s.height)
      ..quadraticBezierTo(
        x0 + w * 0.5,
        top + s.height * 0.25,
        x0 + w * 0.78,
        s.height,
      )
      ..close();
    c.drawPath(inset, i);
  }
}

void _catEars(Canvas c, Size s) =>
    _ears(c, s, const Color(0xFF2B2B33), const Color(0xFFFF8FC8));

void _bunnyEars(Canvas c, Size s) =>
    _ears(c, s, const Color(0xFFFFFFFF), const Color(0xFFFFB3D9), tall: true);

void _heart(Canvas c, Offset at, double r, Paint p) {
  final path = Path()
    ..moveTo(at.dx, at.dy + r * 0.9)
    ..cubicTo(
      at.dx - r * 1.6,
      at.dy - r * 0.2,
      at.dx - r * 0.6,
      at.dy - r * 1.3,
      at.dx,
      at.dy - r * 0.4,
    )
    ..cubicTo(
      at.dx + r * 0.6,
      at.dy - r * 1.3,
      at.dx + r * 1.6,
      at.dy - r * 0.2,
      at.dx,
      at.dy + r * 0.9,
    )
    ..close();
  c.drawPath(path, p);
}

void _hearts(Canvas c, Size s) {
  final colors = [
    const Color(0xFFFF2D87),
    const Color(0xFFB84DFF),
    const Color(0xFFFF5C5C),
  ];
  for (var k = 0; k < 5; k++) {
    final a = math.pi * (0.1 + 0.2 * k);
    final at = Offset(
      s.width * (0.5 - 0.42 * math.cos(a)),
      s.height * (0.85 - 0.6 * math.sin(a)),
    );
    _heart(
      c,
      at,
      s.height * (k.isEven ? 0.2 : 0.15),
      Paint()..color = colors[k % 3],
    );
  }
}

void _mustache(Canvas c, Size s) {
  final p = Paint()..color = const Color(0xFF3A2415);
  for (final left in [true, false]) {
    final sign = left ? -1.0 : 1.0;
    final cx = s.width / 2;
    final path = Path()
      ..moveTo(cx, s.height * 0.3)
      ..quadraticBezierTo(
        cx + sign * s.width * 0.25,
        -s.height * 0.1,
        cx + sign * s.width * 0.48,
        s.height * 0.55,
      )
      ..quadraticBezierTo(
        cx + sign * s.width * 0.25,
        s.height * 0.95,
        cx,
        s.height * 0.6,
      )
      ..close();
    c.drawPath(path, p);
  }
}

void _blush(Canvas c, Size s) {
  for (final x in [0.18, 0.82]) {
    final at = Offset(s.width * x, s.height * 0.5);
    c.drawCircle(
      at,
      s.height * 0.5,
      Paint()
        ..shader = ui.Gradient.radial(at, s.height * 0.5, [
          const Color(0x99FF5A8A),
          const Color(0x00FF5A8A),
        ]),
    );
  }
}

void _clownNose(Canvas c, Size s) {
  final r = s.width / 2;
  final at = Offset(r, s.height / 2);
  c.drawCircle(
    at,
    r * 0.95,
    Paint()
      ..shader = ui.Gradient.radial(at.translate(-r * 0.3, -r * 0.3), r, [
        const Color(0xFFFF6B6B),
        const Color(0xFFC40000),
      ]),
  );
  c.drawCircle(
    at.translate(-r * 0.35, -r * 0.35),
    r * 0.2,
    Paint()..color = const Color(0x88FFFFFF),
  );
}

final arStickers = <ArSticker>[
  const ArSticker('none', 'None', '⭕'),
  const ArSticker(
    'shades',
    'Shades',
    '🕶️',
    widthScale: 0.95,
    aspect: 0.36,
    anchorY: 0.4,
    draw: _glasses,
  ),
  const ArSticker(
    'crown',
    'Crown',
    '👑',
    widthScale: 0.8,
    aspect: 0.5,
    anchorY: -0.3,
    draw: _crown,
  ),
  const ArSticker(
    'cat',
    'Cat ears',
    '🐱',
    widthScale: 1.2,
    aspect: 0.45,
    anchorY: -0.15,
    draw: _catEars,
  ),
  const ArSticker(
    'bunny',
    'Bunny',
    '🐰',
    widthScale: 1.1,
    aspect: 0.8,
    anchorY: -0.35,
    draw: _bunnyEars,
  ),
  const ArSticker(
    'hearts',
    'Hearts',
    '💕',
    widthScale: 1.5,
    aspect: 0.5,
    anchorY: -0.2,
    draw: _hearts,
  ),
  const ArSticker(
    'mustache',
    'Mustache',
    '🥸',
    widthScale: 0.5,
    aspect: 0.3,
    anchorY: 0.74,
    draw: _mustache,
  ),
  const ArSticker(
    'blush',
    'Blush',
    '😊',
    widthScale: 0.85,
    aspect: 0.22,
    anchorY: 0.62,
    draw: _blush,
  ),
  const ArSticker(
    'clown',
    'Clown nose',
    '🤡',
    widthScale: 0.22,
    aspect: 1,
    anchorY: 0.6,
    draw: _clownNose,
  ),
];

ArSticker arStickerById(String id) =>
    arStickers.firstWhere((s) => s.id == id, orElse: () => arStickers[0]);

/// Draws [sticker] on [face] over the camera preview. The preview's box is
/// the upright picture; [mirrored] flips it like the front camera preview.
class ArPainter extends CustomPainter {
  ArPainter({required this.face, required this.sticker, this.mirrored = false});
  final FacePoint? face;
  final ArSticker sticker;
  final bool mirrored;

  @override
  void paint(Canvas canvas, Size size) {
    final f = face;
    final draw = sticker.draw;
    if (f == null || !f.found || draw == null) return;
    final p = sticker.placeOn(f);
    final w = p.w * size.width;
    final h = w * sticker.aspect;
    final cx = (mirrored ? 1 - p.x : p.x) * size.width;
    final cy = p.y * size.height;
    canvas.save();
    canvas.translate(cx - w / 2, cy - h / 2);
    draw(canvas, Size(w, h));
    canvas.restore();
  }

  @override
  bool shouldRepaint(ArPainter old) =>
      old.face != face || old.sticker != sticker || old.mirrored != mirrored;
}

/// Renders [sticker] to a transparent PNG [width] pixels wide.
Future<void> writeStickerPng(
  ArSticker sticker,
  String path, {
  int width = 512,
}) async {
  final height = (width * sticker.aspect).round().clamp(1, 4096);
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  sticker.draw?.call(canvas, Size(width.toDouble(), height.toDouble()));
  final image = await rec.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  await File(path).writeAsBytes(data!.buffer.asUint8List());
}

// ---- Burning the sticker into a clip ----

String _n(double v) => v.toStringAsFixed(4);

/// The sticker's width for the whole clip, as a fraction of the picture
/// width: the middle face size, so it doesn't jump about.
double arStickerWidth(List<FacePoint> track, ArSticker sticker) {
  final ws = track.where((f) => f.found).map((f) => f.w).toList()..sort();
  if (ws.isEmpty) return 0;
  return (ws[ws.length ~/ 2] * sticker.widthScale).clamp(0.02, 2.0);
}

/// FFmpeg sendcmd lines that move the sticker along [track]: between two
/// face points it slides smoothly; where there's no face it's moved away.
String arCommands(List<FacePoint> track, ArSticker sticker) {
  final lines = <String>[];
  const away = "'-10000'";
  for (var i = 0; i < track.length; i++) {
    final a = track[i];
    final t0 = a.t < 0 ? 0.0 : a.t;
    if (!a.found) {
      lines.add('${_n(t0)} overlay@ar x $away, overlay@ar y $away;');
      continue;
    }
    final pa = sticker.placeOn(a);
    final b = i + 1 < track.length && track[i + 1].found ? track[i + 1] : null;
    final pb = b == null ? pa : sticker.placeOn(b);
    final dt = b == null ? 1.0 : math.max(0.001, b.t - a.t);
    String lerp(double from, double to, String size, String own) =>
        "'$size*((${_n(from)})+(${_n(to - from)})*(t-${_n(t0)})/${_n(dt)})-$own/2'";
    lines.add(
      '${_n(t0)} overlay@ar x ${lerp(pa.x, pb.x, 'W', 'w')}, '
      'overlay@ar y ${lerp(pa.y, pb.y, 'H', 'h')};',
    );
  }
  return lines.join('\n');
}

/// Burns [stickerPng] into [input], moved by the commands in [commandsPath]
/// (from [arCommands]). [widthFraction] is from [arStickerWidth].
List<String> arBakeArgs({
  required String input,
  required String stickerPng,
  required String commandsPath,
  required double widthFraction,
  required String out,
  required String videoCodec,
}) => [
  '-i',
  input,
  '-loop',
  '1',
  '-framerate',
  '30',
  '-i',
  stickerPng,
  '-filter_complex',
  '[1:v]format=rgba[ar_s];'
      "[ar_s][0:v]scale2ref=w='main_w*${_n(widthFraction)}':h='ow/a'[ar_z][ar_b];"
      '[ar_b]sendcmd=f=$commandsPath[ar_c];'
      '[ar_c][ar_z]overlay@ar=x=-10000:y=-10000:eval=frame:shortest=1[ar_v]',
  '-map',
  '[ar_v]',
  '-map',
  '0:a?',
  ...encodeArgs(videoCodec, out),
];

/// Keeps face points at most every [step] seconds, so the commands stay
/// short (the face finder can run faster than that).
List<FacePoint> thinTrack(List<FacePoint> track, {double step = 0.08}) {
  final out = <FacePoint>[];
  for (final f in track) {
    if (out.isEmpty || f.t - out.last.t >= step || f.found != out.last.found) {
      out.add(f);
    }
  }
  return out;
}
