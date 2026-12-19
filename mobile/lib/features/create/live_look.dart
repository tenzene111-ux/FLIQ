import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Live previews of effects and beauty on the camera. They're close to what
/// FFmpeg makes in the finished video (effects.dart); effects that need
/// several frames show in the editor instead.

/// Effects the camera can show live.
const liveEffectIds = {
  'vhs',
  'glitch',
  'dream',
  'mirror',
  'negative',
  'spotlight',
  'comic',
};

const _invert = <double>[
  -1, 0, 0, 0, 255, //
  0, -1, 0, 0, 255, //
  0, 0, -1, 0, 255, //
  0, 0, 0, 1, 0, //
];

List<double> _only(int channel, double alpha) => [
  if (channel == 0) ...[1, 0, 0, 0, 0] else ...[0, 0, 0, 0, 0],
  if (channel == 1) ...[0, 1, 0, 0, 0] else ...[0, 0, 0, 0, 0],
  if (channel == 2) ...[0, 0, 1, 0, 0] else ...[0, 0, 0, 0, 0],
  0,
  0,
  0,
  alpha,
  0,
];

/// Brighter, warmer and a little softer, like beautyFilter in effects.dart.
List<double> _beautyMatrix(int level) {
  final b = 10.0 * level;
  return [
    1.02, 0, 0, 0, b + 4, //
    0, 1.0, 0, 0, b, //
    0, 0, 0.98, 0, b - 2, //
    0, 0, 0, 1, 0, //
  ];
}

/// Wraps the camera [build]er (called once per copy it needs) with the live
/// look for [effectId] and [beauty] (0..3).
Widget liveLook({
  required Widget Function() build,
  required String effectId,
  required int beauty,
}) {
  Widget view = build();
  if (beauty > 0) {
    final l = beauty.clamp(1, 3);
    view = ColorFiltered(
      colorFilter: ColorFilter.matrix(_beautyMatrix(l)),
      child: Stack(
        fit: StackFit.expand,
        children: [
          view,
          Opacity(
            opacity: 0.25 + 0.12 * l,
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(
                sigmaX: 1.5 + 1.5 * l,
                sigmaY: 1.5 + 1.5 * l,
              ),
              child: build(),
            ),
          ),
        ],
      ),
    );
  }
  switch (effectId) {
    case 'negative':
      return ColorFiltered(
        colorFilter: const ColorFilter.matrix(_invert),
        child: view,
      );
    case 'comic':
      return ColorFiltered(
        colorFilter: const ColorFilter.matrix([
          1.6, 0, 0, 0, -60, //
          0, 1.6, 0, 0, -60, //
          0, 0, 1.6, 0, -60, //
          0, 0, 0, 1, 0, //
        ]),
        child: view,
      );
    case 'vhs':
    case 'glitch':
      final shift = effectId == 'glitch' ? 10.0 : 4.0;
      return Stack(
        fit: StackFit.expand,
        children: [
          view,
          Transform.translate(
            offset: Offset(-shift, 0),
            child: ColorFiltered(
              colorFilter: ColorFilter.matrix(_only(0, 0.35)),
              child: build(),
            ),
          ),
          Transform.translate(
            offset: Offset(shift, effectId == 'glitch' ? 4 : 0),
            child: ColorFiltered(
              colorFilter: ColorFilter.matrix(_only(2, 0.35)),
              child: build(),
            ),
          ),
          if (effectId == 'vhs') const _Vignette(strength: 0.5),
        ],
      );
    case 'dream':
      return Stack(
        fit: StackFit.expand,
        children: [
          view,
          Opacity(
            opacity: 0.45,
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
              child: build(),
            ),
          ),
        ],
      );
    case 'mirror':
      return LayoutBuilder(
        builder: (context, box) {
          final half = ClipRect(
            child: Align(
              alignment: Alignment.centerLeft,
              widthFactor: 0.5,
              child: SizedBox(
                width: box.maxWidth,
                height: box.maxHeight,
                child: build(),
              ),
            ),
          );
          return Row(
            children: [
              half,
              Transform.flip(flipX: true, child: half),
            ],
          );
        },
      );
    case 'spotlight':
      return Stack(
        fit: StackFit.expand,
        children: [view, const _Vignette(strength: 0.85)],
      );
  }
  return view;
}

class _Vignette extends StatelessWidget {
  const _Vignette({required this.strength});
  final double strength;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          radius: 0.95,
          colors: [
            Colors.transparent,
            Colors.black.withValues(alpha: strength),
          ],
          stops: const [0.55, 1],
        ),
      ),
    ),
  );
}
