import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'fliq_widgets.dart';

/// The Liquid Glass look: clear panes that blur what's behind them, with a
/// light rim. Put a [BackdropGroup] around panes that don't overlap, so the
/// phone only blurs once for all of them.
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.radius = 31,
    this.padding = EdgeInsets.zero,
    this.width,
    this.height,
    this.blur = true,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final double? width;
  final double? height;

  /// Off for panes in long lists, or over something already blurred: they
  /// look the same and cost nothing.
  final bool blur;

  /// Blurs, then deepens the colours and darkens a little, so white text
  /// stays readable over a bright video.
  static final _filter = _clear(blur: 10, brightness: 0.66);

  @override
  Widget build(BuildContext context) {
    final pane = CustomPaint(
      painter: _PanePainter(radius, solid: !blur),
      foregroundPainter: _RimPainter(radius),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(padding: padding, child: child),
      ),
    );
    return SizedBox(
      width: width,
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: blur
            ? BackdropFilter.grouped(filter: _filter, child: pane)
            : pane,
      ),
    );
  }
}

RRect _shape(Size size, double radius, [double inset = 0]) {
  final r = (Offset.zero & size).deflate(inset);
  final most = r.shortestSide / 2;
  return RRect.fromRectAndRadius(
    r,
    Radius.circular((radius - inset).clamp(0, most < 0 ? 0 : most)),
  );
}

class _PanePainter extends CustomPainter {
  const _PanePainter(this.radius, {required this.solid});
  final double radius;

  /// Nothing darkens what's behind, so the pane does it itself.
  final bool solid;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final shape = _shape(size, radius);
    if (solid)
      canvas.drawRRect(shape, Paint()..color = const Color(0x47000000));
    canvas.drawRRect(
      shape,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment(-0.35, -1),
          end: Alignment(0.35, 1),
          colors: [Color(0x38FFFFFF), Color(0x14FFFFFF), Color(0x26FFFFFF)],
          stops: [0, 0.5, 1],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(_PanePainter old) =>
      old.radius != radius || old.solid != solid;
}

class _RimPainter extends CustomPainter {
  const _RimPainter(this.radius);
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.drawRRect(
      _shape(size, radius, 0.6),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xB8FFFFFF),
            Color(0x4DFFFFFF),
            Color(0x29FFFFFF),
            Color(0x73FFFFFF),
          ],
          stops: [0, 0.35, 0.65, 1],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(_RimPainter old) => old.radius != radius;
}

/// A round glass button.
class GlassButton extends StatelessWidget {
  const GlassButton({
    super.key,
    required this.label,
    required this.onTap,
    required this.child,
    this.size = 42,
    this.blur = true,
  });

  final String label;
  final VoidCallback onTap;
  final Widget child;
  final double size;
  final bool blur;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    excludeFromSemantics: true,
    child: Semantics(
      button: true,
      label: label,
      child: PressScale(
        onTap: onTap,
        child: Glass(
          radius: size / 2,
          width: size,
          height: size,
          blur: blur,
          child: Center(child: child),
        ),
      ),
    ),
  );
}

/// Turns a picture into the soft, colourful light behind a page of panes.
final glassBackdrop = _clear(blur: 16, brightness: 0.95);

/// A blur whose colours are deepened (saturation 1.6) and dimmed.
ImageFilter _clear({required double blur, required double brightness}) {
  const s = 1.6;
  final b = brightness;
  final red = 0.2126 * (1 - s) * b;
  final green = 0.7152 * (1 - s) * b;
  final blue = 0.0722 * (1 - s) * b;
  return ImageFilter.compose(
    outer: ColorFilter.matrix([
      red + s * b, green, blue, 0, 0, //
      red, green + s * b, blue, 0, 0, //
      red, green, blue + s * b, 0, 0, //
      0, 0, 0, 1, 0, //
    ]),
    inner: ImageFilter.blur(
      sigmaX: blur,
      sigmaY: blur,
      tileMode: TileMode.mirror,
    ),
  );
}

/// The lighter patch that marks what's chosen inside a glass bar.
const glassChosen = Color(0x38FFFFFF);
