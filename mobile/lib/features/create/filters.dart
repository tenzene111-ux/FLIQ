import 'dart:math' as math;

/// The website's filters (src/store/create-draft.ts), as one colour matrix
/// each so the preview and the finished video look the same.
class VideoFilter {
  const VideoFilter(this.id, this.label, this.steps);

  final String id;
  final String label;

  /// CSS-style steps, applied in order: (name, amount).
  final List<(String, double)> steps;

  bool get isNone => steps.isEmpty;

  /// 4x5 matrix (rows r, g, b, a; last column is an offset 0..255) for
  /// Flutter's ColorFilter.matrix.
  List<double> get matrix {
    var m = _identity();
    for (final (name, amount) in steps) {
      m = _multiply(_step(name, amount), m);
    }
    return m;
  }

  /// The same colour change as an FFmpeg filter, or null for "Original".
  String? get ffmpeg {
    if (isNone) return null;
    final m = matrix;
    String n(double v) => v.toStringAsFixed(4);
    final mixer =
        'colorchannelmixer='
        'rr=${n(m[0])}:rg=${n(m[1])}:rb=${n(m[2])}:'
        'gr=${n(m[5])}:gg=${n(m[6])}:gb=${n(m[7])}:'
        'br=${n(m[10])}:bg=${n(m[11])}:bb=${n(m[12])}';
    String lut(double offset) {
      final o = offset.round();
      if (o == 0) return 'val';
      return 'clip(val${o > 0 ? '+' : ''}$o\\,0\\,255)';
    }

    final offsets = [m[4], m[9], m[14]];
    final parts = ['format=rgb24', mixer];
    if (offsets.any((o) => o.round() != 0)) {
      parts.add(
        'lutrgb=r=${lut(offsets[0])}:g=${lut(offsets[1])}:b=${lut(offsets[2])}',
      );
    }
    return parts.join(',');
  }
}

const videoFilters = [
  VideoFilter('none', 'Original', []),
  VideoFilter('vivid', 'Vivid', [('saturate', 1.5), ('contrast', 1.1)]),
  VideoFilter('bw', 'B&W', [('grayscale', 1), ('contrast', 1.1)]),
  VideoFilter('warm', 'Warm', [
    ('sepia', 0.35),
    ('saturate', 1.3),
    ('brightness', 1.05),
  ]),
  VideoFilter('cool', 'Cool', [
    ('hue-rotate', -15),
    ('saturate', 1.2),
    ('brightness', 1.02),
  ]),
  VideoFilter('vintage', 'Vintage', [
    ('sepia', 0.5),
    ('contrast', 0.9),
    ('brightness', 0.95),
    ('saturate', 0.8),
  ]),
  VideoFilter('soft', 'Soft', [
    ('brightness', 1.08),
    ('contrast', 0.92),
    ('saturate', 1.05),
  ]),
];

VideoFilter filterById(String id) =>
    videoFilters.firstWhere((f) => f.id == id, orElse: () => videoFilters[0]);

List<double> _identity() => [
  1, 0, 0, 0, 0, //
  0, 1, 0, 0, 0,
  0, 0, 1, 0, 0,
  0, 0, 0, 1, 0,
];

/// a * b for 4x5 affine colour matrices.
List<double> _multiply(List<double> a, List<double> b) {
  final out = List<double>.filled(20, 0);
  for (var r = 0; r < 4; r++) {
    for (var c = 0; c < 5; c++) {
      var v = c == 4 ? a[r * 5 + 4] : 0.0;
      for (var k = 0; k < 4; k++) {
        v += a[r * 5 + k] * b[k * 5 + c];
      }
      out[r * 5 + c] = v;
    }
  }
  return out;
}

List<double> _rgb(List<double> m3, [List<double> offset = const [0, 0, 0]]) => [
  m3[0], m3[1], m3[2], 0, offset[0], //
  m3[3], m3[4], m3[5], 0, offset[1],
  m3[6], m3[7], m3[8], 0, offset[2],
  0, 0, 0, 1, 0,
];

/// The matrices from the CSS Filter Effects spec.
List<double> _step(String name, double a) {
  switch (name) {
    case 'grayscale':
      final g = 1 - a.clamp(0, 1);
      return _rgb([
        0.2126 + 0.7874 * g,
        0.7152 - 0.7152 * g,
        0.0722 - 0.0722 * g,
        0.2126 - 0.2126 * g,
        0.7152 + 0.2848 * g,
        0.0722 - 0.0722 * g,
        0.2126 - 0.2126 * g,
        0.7152 - 0.7152 * g,
        0.0722 + 0.9278 * g,
      ]);
    case 'sepia':
      final s = 1 - a.clamp(0, 1);
      return _rgb([
        0.393 + 0.607 * s,
        0.769 - 0.769 * s,
        0.189 - 0.189 * s,
        0.349 - 0.349 * s,
        0.686 + 0.314 * s,
        0.168 - 0.168 * s,
        0.272 - 0.272 * s,
        0.534 - 0.534 * s,
        0.131 + 0.869 * s,
      ]);
    case 'saturate':
      return _rgb([
        0.213 + 0.787 * a,
        0.715 - 0.715 * a,
        0.072 - 0.072 * a,
        0.213 - 0.213 * a,
        0.715 + 0.285 * a,
        0.072 - 0.072 * a,
        0.213 - 0.213 * a,
        0.715 - 0.715 * a,
        0.072 + 0.928 * a,
      ]);
    case 'hue-rotate':
      final rad = a * math.pi / 180;
      final c = math.cos(rad), s = math.sin(rad);
      return _rgb([
        0.213 + c * 0.787 - s * 0.213,
        0.715 - c * 0.715 - s * 0.715,
        0.072 - c * 0.072 + s * 0.928,
        0.213 - c * 0.213 + s * 0.143,
        0.715 + c * 0.285 + s * 0.140,
        0.072 - c * 0.072 - s * 0.283,
        0.213 - c * 0.213 - s * 0.787,
        0.715 - c * 0.715 + s * 0.715,
        0.072 + c * 0.928 + s * 0.072,
      ]);
    case 'brightness':
      return _rgb([a, 0, 0, 0, a, 0, 0, 0, a]);
    case 'contrast':
      final o = (0.5 - 0.5 * a) * 255;
      return _rgb([a, 0, 0, 0, a, 0, 0, 0, a], [o, o, o]);
  }
  return _identity();
}
