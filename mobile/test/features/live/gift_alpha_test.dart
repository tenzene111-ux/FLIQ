import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fliq_mobile/features/live/gift_video.dart';

/// A gift video frame: a red-over-green gift, solid on its left half, half
/// see-through on its right half, and with nothing in its bottom quarter.
class _Frame extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 1080, size.height / 1280);
    void box(double x, double y, double w, double h, int color) => canvas
        .drawRect(Rect.fromLTWH(x, y, w, h), Paint()..color = Color(color));
    box(0, 0, 1080, 1280, 0xFF000000);
    box(0, 0, 360, 480, 0xFFFF0000);
    box(0, 480, 360, 480, 0xFF00FF00);
    box(360, 0, 360, 480, 0xFF800000);
    box(360, 480, 360, 480, 0xFF008000);
    box(720, 0, 180, 480, 0xFFFFFFFF);
    box(900, 0, 180, 480, 0xFF808080);
  }

  @override
  bool shouldRepaint(_Frame old) => false;
}

void main() {
  // Flutter 3.47 stopped storing pictures upside down on OpenGL phones. A
  // shader that still turns them there reads the wrong half of the file and
  // draws nothing (the gift is heard, not seen). These tests can't run OpenGL.
  test('the gift is only turned on old Flutter versions', () {
    final code = File('shaders/gift_alpha.frag').readAsStringSync();
    expect(code, contains('!defined(IMPELLER_OPENGLES_UNFLIPPED_DEPRECATED)'));
    expect(code, isNot(contains('#ifdef IMPELLER_TARGET_OPENGLES')));
  });

  // Needs the renderer phones use: flutter test --enable-impeller <this file>
  final skip = !ui.ImageFilter.isShaderFilterSupported;

  for (final (name, size) in [
    ('a tall phone', const Size(360, 780)),
    ('a wide screen', const Size(700, 600)),
  ]) {
    testWidgets('a gift video frame becomes a see-through gift on $name', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final program = await tester.runAsync(
        () => ui.FragmentProgram.fromAsset('shaders/gift_alpha.frag'),
      );
      final key = GlobalKey();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              key: key,
              child: SizedBox.fromSize(
                size: size,
                child: ColoredBox(
                  color: const Color(0xFF0000FF),
                  child: GiftAlpha(
                    shader: program!.fragmentShader(),
                    child: CustomPaint(painter: _Frame()),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final pixels = (await tester.runAsync(() async {
        final image =
            await (key.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary)
                .toImage();
        return image.toByteData();
      }))!;
      // The colour at a place in the gift (0..1 across and down).
      void expectAt(double gx, double gy, List<int> rgb) {
        final giftWidth = size.height * 9 / 16;
        final x = (size.width / 2 + (gx - 0.5) * giftWidth).round();
        final y = (size.height * gy).round();
        final at = (y * size.width.round() + x) * 4;
        for (var i = 0; i < 3; i++) {
          expect(
            pixels.getUint8(at + i),
            closeTo(rgb[i], 8),
            reason: 'colour $i at $gx, $gy',
          );
        }
      }

      expectAt(0.3, 0.2, [255, 0, 0]);
      expectAt(0.3, 0.6, [0, 255, 0]);
      expectAt(0.7, 0.2, [128, 0, 127]); // half the blue shows through
      expectAt(0.7, 0.6, [0, 128, 127]);
      expectAt(0.5, 0.9, [0, 0, 255]);
      if (size.width > size.height * 9 / 16) expectAt(-0.2, 0.2, [0, 0, 255]);
    }, skip: skip);
  }
}
