import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'edit_draft.dart';

/// Size of text and stickers relative to the video's height, shared by the
/// editor preview and the finished video so they match.
double textSizeFor(double height, double scale) => height * 0.042 * scale;
double stickerSizeFor(double height, double scale) => height * 0.08 * scale;

TextStyle layerTextStyle(TextLayer t, double height) => TextStyle(
  fontFamily: 'Outfit',
  fontWeight: FontWeight.w800,
  fontSize: textSizeFor(height, t.scale),
  height: 1.15,
  color: t.background
      ? (t.color.computeLuminance() > 0.5 ? Colors.black : Colors.white)
      : t.color,
  shadows: t.background
      ? null
      : const [Shadow(blurRadius: 6, color: Colors.black54)],
);

/// Draws the text and stickers on a transparent [width]x[height] picture,
/// as a PNG, to lay over the video.
Future<Uint8List> renderOverlayPng(
  List<TextLayer> texts,
  List<StickerLayer> stickers, {
  int width = 720,
  int height = 1280,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final h = height.toDouble();
  final w = width.toDouble();

  for (final s in stickers) {
    final painter = TextPainter(
      text: TextSpan(
        text: s.emoji,
        style: TextStyle(fontSize: stickerSizeFor(h, s.scale)),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(
      canvas,
      Offset(s.x * w - painter.width / 2, s.y * h - painter.height / 2),
    );
  }

  for (final t in texts) {
    final painter = TextPainter(
      text: TextSpan(text: t.text, style: layerTextStyle(t, h)),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: w * 0.86);
    final topLeft = Offset(
      t.x * w - painter.width / 2,
      t.y * h - painter.height / 2,
    );
    if (t.background) {
      final pad = textSizeFor(h, t.scale) * 0.3;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          (topLeft & painter.size).inflate(pad),
          Radius.circular(pad),
        ),
        Paint()..color = t.color,
      );
    }
    painter.paint(canvas, topLeft);
  }

  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}
