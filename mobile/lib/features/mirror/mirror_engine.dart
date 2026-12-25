import 'dart:math' as math;

import 'package:flutter/painting.dart';
import 'package:vector_math/vector_math_64.dart' show Matrix4, Vector3;

/// The small 3D engine behind FLIQ MIRROR. Spaces are flat panels placed in
/// 3D by a template and drawn with Flutter's own transforms, so there's no
/// heavy 3D engine to download and it runs smoothly on ordinary phones.
///
/// World: x to the right, y down (like the screen), z away from the start.
/// The camera stands on the floor and turns left and right (yaw).

/// How strongly things shrink with distance (the focal length, in pixels).
const double kFocal = 520;

/// Things nearer than this to the eye, or farther than [kFar], aren't drawn.
const double kNear = 60;
const double kFar = 3200;

/// Where one thing sits in a space.
class Placement {
  const Placement({
    required this.x,
    required this.y,
    required this.z,
    required this.rotY,
    required this.width,
    required this.height,
  });
  final double x, y, z;

  /// Which way it faces, in radians (0 = facing the start, towards -z).
  final double rotY;
  final double width, height;
}

class MirrorCamera {
  const MirrorCamera({this.x = 0, this.z = 0, this.yaw = 0});
  final double x, z;

  /// Turned to the right by this many radians (0 = looking along +z).
  final double yaw;

  MirrorCamera copyWith({double? x, double? z, double? yaw}) =>
      MirrorCamera(x: x ?? this.x, z: z ?? this.z, yaw: yaw ?? this.yaw);

  /// Moves [d] forward (negative = back), staying inside [limit] of the middle.
  MirrorCamera walk(double d, {required double limit}) {
    var nx = x + math.sin(yaw) * d;
    var nz = z + math.cos(yaw) * d;
    final r = math.sqrt(nx * nx + nz * nz);
    if (r > limit) {
      nx *= limit / r;
      nz *= limit / r;
    }
    return copyWith(x: nx, z: nz);
  }

  /// World → view: the camera at the origin looking along +z.
  Matrix4 get view =>
      Matrix4.rotationY(-yaw)..multiply(Matrix4.translationValues(-x, 0, -z));
}

/// One thing ready to draw: its full transform and how far away it is.
class Projected {
  const Projected(this.index, this.matrix, this.depth);
  final int index;
  final Matrix4 matrix;
  final double depth;
}

/// Where a world point lands on screen, or null if it's behind you.
/// [horizon] is how far down the screen eye level is (0.5 = the middle).
Offset? projectPoint(
  Vector3 world,
  MirrorCamera cam,
  Size screen, {
  double horizon = 0.5,
}) {
  final v = cam.view.transformed3(world);
  final w = 1 + v.z / kFocal;
  if (v.z < -kFocal + kNear) return null;
  return Offset(screen.width / 2 + v.x / w, screen.height * horizon + v.y / w);
}

/// Works out what's visible, far to near (so near things draw on top), with
/// each panel's transform. Panels facing away or out of view are skipped.
List<Projected> projectAll(
  List<Placement> items,
  MirrorCamera cam,
  Size screen, {
  double horizon = 0.5,
}) {
  final view = cam.view;
  final out = <Projected>[];
  for (var i = 0; i < items.length; i++) {
    final p = items[i];
    final c = view.transformed3(Vector3(p.x, p.y, p.z));
    final eye = c.z + kFocal; // distance in front of the eye
    if (eye < kNear || eye > kFar) continue;
    // Roughly inside the view, with room for the panel's own width.
    final halfView = (screen.width / 2) * eye / kFocal + p.width;
    if (c.x.abs() > halfView) continue;
    // Skip panels seen from behind.
    final facing = p.rotY - cam.yaw;
    final nx = -math.sin(facing), nz = -math.cos(facing);
    final toEyeX = -c.x, toEyeZ = -kFocal - c.z;
    if (nx * toEyeX + nz * toEyeZ <= 0) continue;
    final perspective = Matrix4.identity()..setEntry(3, 2, 1 / kFocal);
    final m =
        Matrix4.translationValues(screen.width / 2, screen.height * horizon, 0)
          ..multiply(perspective)
          ..multiply(view)
          ..multiply(Matrix4.translationValues(p.x, p.y, p.z))
          ..multiply(Matrix4.rotationY(p.rotY))
          ..multiply(Matrix4.translationValues(-p.width / 2, -p.height / 2, 0));
    out.add(Projected(i, m, eye));
  }
  out.sort((a, b) => b.depth.compareTo(a.depth));
  return out;
}

/// How big a space is, so the camera can't walk out of it.
double spaceRadius(String template) => switch (template) {
  'garden' => 900,
  'orbit' => 950,
  _ => 700,
};

/// Where the camera starts: near the edge, looking at the centrepiece.
MirrorCamera startCamera(String template) => MirrorCamera(
  z: -spaceRadius(template) * (template == 'orbit' ? 0.0 : 0.55),
);

/// Places [n] things (the first is the centrepiece) by template.
List<Placement> layout(String template, int n) {
  if (n <= 0) return const [];
  final r = spaceRadius(template);
  switch (template) {
    case 'studio':
      // A curved wall of screens in front, the centrepiece in the middle.
      final order = _fromMiddle(n);
      return [
        for (var i = 0; i < n; i++)
          () {
            final slot = order[i];
            // Radians apart along the curve, closer together when there's more.
            final double a = slot * math.min(0.36, 2.8 / ((n + 1) ~/ 2));
            final big = i == 0;
            return Placement(
              x: math.sin(a) * r * 0.9,
              y: big ? -40 : (slot.abs() % 2 == 1 ? -150 : 70),
              z: math.cos(a) * r * 0.9,
              rotY: a,
              width: big ? 300 : 190,
              height: big ? 400 : 250,
            );
          }(),
      ];
    case 'garden':
      // Stands in two rings around the middle; the centrepiece straight ahead.
      return [
        for (var i = 0; i < n; i++)
          () {
            if (i == 0) {
              return Placement(
                x: 0,
                y: -20,
                z: r * 0.45,
                rotY: 0,
                width: 260,
                height: 340,
              );
            }
            final inner = i <= 6;
            final k = inner ? i - 1 : i - 7;
            final count = inner ? math.min(6, n - 1) : n - 7;
            final ring = inner ? r * 0.7 : r * 0.95;
            final a = math.pi + (k + 0.5) * 2 * math.pi / math.max(count, 1);
            return Placement(
              x: math.sin(a) * ring,
              y: 20,
              z: math.cos(a) * ring,
              rotY: a,
              width: 180,
              height: 230,
            );
          }(),
      ];
    case 'orbit':
      // Floating all around you, rising and falling.
      return [
        for (var i = 0; i < n; i++)
          () {
            final a = i * 2 * math.pi / n;
            final big = i == 0;
            return Placement(
              x: math.sin(a) * r * 0.75,
              y: big ? -30 : math.sin(i * 1.7) * 160,
              z: math.cos(a) * r * 0.75,
              rotY: a,
              width: big ? 280 : 180,
              height: big ? 360 : 230,
            );
          }(),
      ];
    default:
      // gallery: a square room, the centrepiece in the middle of the far
      // wall and the rest spaced evenly along the walls.
      final out = <Placement>[
        Placement(x: 0, y: -30, z: r, rotY: 0, width: 320, height: 420),
      ];
      final side = r * 2;
      for (var i = 1; i < n; i++) {
        // Distance clockwise around the walls from the centrepiece.
        final t = (i / n) * side * 4;
        final (x, z, rot) = _onWall(t, r);
        out.add(
          Placement(x: x, y: -10, z: z, rotY: rot, width: 200, height: 260),
        );
      }
      return out;
  }
}

/// A point [t] along the walls of a square room (half-width [r]), measured
/// clockwise from the middle of the far wall, and which way the wall faces.
(double, double, double) _onWall(double t, double r) {
  final inset = r - 4;
  if (t < r) {
    return (t.clamp(-inset, inset), r, 0); // far wall, right half
  }
  t -= r;
  if (t < 2 * r) {
    return (r, (r - t).clamp(-inset, inset), math.pi / 2); // right wall
  }
  t -= 2 * r;
  if (t < 2 * r) {
    return ((r - t).clamp(-inset, inset), -r, math.pi); // back wall
  }
  t -= 2 * r;
  if (t < 2 * r) {
    return (-r, (-r + t).clamp(-inset, inset), -math.pi / 2); // left wall
  }
  t -= 2 * r;
  return ((-r + t).clamp(-inset, inset), r, 0); // far wall, left half
}

/// 0, 1, -1, 2, -2, … so the centrepiece sits in the middle of a curve.
List<int> _fromMiddle(int n) => [
  for (var i = 0; i < n; i++) i == 0 ? 0 : (i.isOdd ? (i + 1) ~/ 2 : -(i ~/ 2)),
];

/// The colours of a theme.
class MirrorPalette {
  const MirrorPalette(this.skyTop, this.skyBottom, this.floor, this.accent);
  final Color skyTop, skyBottom, floor, accent;
}

MirrorPalette paletteOf(String theme) => switch (theme) {
  'ocean' => const MirrorPalette(
    Color(0xFF031B34),
    Color(0xFF0E4D7A),
    Color(0xFF04131F),
    Color(0xFF22D3EE),
  ),
  'sunset' => const MirrorPalette(
    Color(0xFF2A0A3D),
    Color(0xFFE0566B),
    Color(0xFF1A0712),
    Color(0xFFFBBF24),
  ),
  'forest' => const MirrorPalette(
    Color(0xFF06201A),
    Color(0xFF1F6B4F),
    Color(0xFF04140F),
    Color(0xFF34D399),
  ),
  'gold' => const MirrorPalette(
    Color(0xFF14100A),
    Color(0xFF6B5320),
    Color(0xFF0C0A06),
    Color(0xFFF5C451),
  ),
  'mono' => const MirrorPalette(
    Color(0xFF0A0A0C),
    Color(0xFF3A3A42),
    Color(0xFF070709),
    Color(0xFFE5E5EA),
  ),
  _ => const MirrorPalette(
    Color(0xFF0B0620),
    Color(0xFF4C1D95),
    Color(0xFF07040F),
    Color(0xFFD946EF),
  ),
};

/// Turning towards a placement: the yaw that looks straight at it from [cam].
double yawTowards(MirrorCamera cam, Placement p) =>
    math.atan2(p.x - cam.x, p.z - cam.z);

/// Where to stand to look at [p] up close: a little in front of it.
MirrorCamera standInFront(Placement p, double limit) {
  final d = 260.0 + p.width * 0.4;
  // A panel faces direction (-sin rotY, -cos rotY).
  var x = p.x - math.sin(p.rotY) * d;
  var z = p.z - math.cos(p.rotY) * d;
  final r = math.sqrt(x * x + z * z);
  if (r > limit) {
    x *= limit / r;
    z *= limit / r;
  }
  final cam = MirrorCamera(x: x, z: z);
  return cam.copyWith(yaw: yawTowards(cam, p));
}

/// The shortest way to turn from [from] to [to] (radians, -pi..pi).
double turnBetween(double from, double to) {
  var d = (to - from) % (2 * math.pi);
  if (d > math.pi) d -= 2 * math.pi;
  return d;
}
