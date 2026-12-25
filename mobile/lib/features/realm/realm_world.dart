import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:vector_math/vector_math_64.dart' show Vector3;

import '../../core/auth/fliq_user.dart';
import '../../core/models/realm.dart';
import '../mirror/mirror_engine.dart';

/// How a world is drawn: the ground and sky for its template, and every
/// object and player as an upright card that always faces you (a
/// "billboard"), using MIRROR's 3D maths. Nothing here talks to the server.

/// World units below eye level where the ground is.
const kGround = 300.0;

/// Size of each kind of thing, in world units.
Size realmSizeOf(String type) => switch (type) {
  'tree' => const Size(170, 230),
  'house' => const Size(230, 200),
  'tower' => const Size(150, 300),
  'rock' => const Size(130, 90),
  'flower' => const Size(110, 80),
  'lamp' => const Size(70, 210),
  'fountain' => const Size(190, 150),
  'bench' => const Size(150, 80),
  'sign' => const Size(200, 130),
  'quiz' => const Size(200, 170),
  'checkpoint' => const Size(160, 210),
  'player' => const Size(100, 150),
  _ => const Size(80, 80), // star, coin, gem
};

IconData realmIconOf(String type) => switch (type) {
  'tree' => Icons.park_rounded,
  'rock' => Icons.landscape_rounded,
  'flower' => Icons.local_florist_rounded,
  'house' => Icons.house_rounded,
  'tower' => Icons.castle_rounded,
  'lamp' => Icons.emoji_objects_rounded,
  'fountain' => Icons.water_drop_rounded,
  'bench' => Icons.chair_alt_rounded,
  'sign' => Icons.signpost_rounded,
  'star' => Icons.star_rounded,
  'coin' => Icons.monetization_on_rounded,
  'gem' => Icons.diamond_rounded,
  'quiz' => Icons.quiz_rounded,
  'checkpoint' => Icons.flag_rounded,
  _ => Icons.circle,
};

Color realmColourOf(String type, Color accent) => switch (type) {
  'tree' => const Color(0xFF3FBF6A),
  'rock' => const Color(0xFF9A93A8),
  'flower' => const Color(0xFFFF7EB6),
  'house' => const Color(0xFFFFB067),
  'tower' => const Color(0xFFB9A7FF),
  'lamp' => const Color(0xFFFFE27A),
  'fountain' => const Color(0xFF5CC8FF),
  'bench' => const Color(0xFFC79A6B),
  'star' => const Color(0xFFFFD54A),
  'coin' => const Color(0xFFFFC233),
  'gem' => const Color(0xFF6CF2E6),
  'checkpoint' => const Color(0xFFFF5A7A),
  _ => accent,
};

/// The palette each template uses when its theme is left as it is.
MirrorPalette realmPalette(String theme) => paletteOf(theme);

/// How far down the screen eye level is in a world (sky above, ground below).
const kHorizon = 0.36;

/// How far behind the player the view is, like a game's follow camera, so
/// nearby things aren't huge.
const kFollow = 650.0;

/// MIRROR's camera sits [kFocal] in front of the eye. In a world the eye
/// follows [kFollow] behind the player, so the drawing camera is moved
/// forward by the difference; things behind the eye are never drawn.
MirrorCamera realmEye(MirrorCamera player) => MirrorCamera(
  x: player.x + math.sin(player.yaw) * (kFocal - kFollow),
  z: player.z + math.cos(player.yaw) * (kFocal - kFollow),
  yaw: player.yaw,
);

/// One thing in the world, placed as a card facing the camera.
Placement realmPlace(double x, double z, String type, MirrorCamera cam) {
  final s = realmSizeOf(type);
  // Collectibles float a little above the ground.
  final lift = realmCollectibles.contains(type) ? 60.0 : 0.0;
  return Placement(
    x: x,
    y: kGround - s.height / 2 - lift,
    z: z,
    rotY: cam.yaw,
    width: s.width,
    height: s.height,
  );
}

double realmDistance(double ax, double az, double bx, double bz) =>
    math.sqrt((ax - bx) * (ax - bx) + (az - bz) * (az - bz));

/// Where to stand to use something: [gap] units in front of it, on your side.
MirrorCamera realmApproach(MirrorCamera cam, double x, double z, double gap) {
  final d = realmDistance(cam.x, cam.z, x, z);
  if (d <= gap) return cam.copyWith(yaw: math.atan2(x - cam.x, z - cam.z));
  final t = (d - gap) / d;
  final nx = cam.x + (x - cam.x) * t;
  final nz = cam.z + (z - cam.z) * t;
  return MirrorCamera(x: nx, z: nz, yaw: math.atan2(x - nx, z - nz));
}

/// A thing drawn as a card: a soft glow, its icon and, for signs and quiz
/// boards, its words.
class RealmThing extends StatelessWidget {
  const RealmThing({
    super.key,
    required this.object,
    required this.accent,
    this.near = false,
  });
  final RealmObject object;
  final Color accent;
  final bool near;

  @override
  Widget build(BuildContext context) {
    final o = object;
    final s = realmSizeOf(o.type);
    final colour = realmColourOf(o.type, accent);
    final board = o.type == 'sign' || o.type == 'quiz';
    return SizedBox(
      width: s.width,
      height: s.height,
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: [
          // Shadow on the ground.
          if (!o.isCollectible)
            Positioned(
              bottom: 0,
              child: Container(
                width: s.width * 0.8,
                height: 16,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.28),
                  borderRadius: BorderRadius.circular(40),
                ),
              ),
            ),
          if (board)
            Positioned.fill(
              bottom: 26,
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF241D35),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: near ? Colors.white : colour,
                    width: near ? 4 : 3,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: colour.withValues(alpha: 0.45),
                      blurRadius: 18,
                    ),
                  ],
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(realmIconOf(o.type), color: colour, size: 30),
                    const SizedBox(height: 6),
                    Flexible(
                      child: Text(
                        o.type == 'quiz'
                            ? (o.question ?? 'Quiz')
                            : (o.label ?? ''),
                        maxLines: 3,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            Positioned.fill(
              bottom: o.isCollectible ? 0 : 8,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: colour.withValues(
                        alpha: near ? 0.8 : (o.isInteractive ? 0.45 : 0.12),
                      ),
                      blurRadius: near ? 40 : 26,
                    ),
                  ],
                ),
                child: FittedBox(
                  child: Icon(realmIconOf(o.type), color: colour),
                ),
              ),
            ),
          if (o.type == 'checkpoint' && o.n != null)
            Positioned(
              top: s.height * 0.28,
              child: Text(
                '${o.n}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  shadows: [Shadow(blurRadius: 6)],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Another player: their picture in a bubble with their name under it.
class RealmAvatar extends StatelessWidget {
  const RealmAvatar({super.key, required this.user, required this.accent});
  final FliqUser user;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final s = realmSizeOf('player');
    final url = user.avatarUrl;
    return SizedBox(
      width: s.width,
      height: s.height,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: accent,
              border: Border.all(color: Colors.white, width: 4),
              boxShadow: [
                BoxShadow(color: accent.withValues(alpha: 0.6), blurRadius: 20),
              ],
              image: url != null && url.isNotEmpty
                  ? DecorationImage(image: NetworkImage(url), fit: BoxFit.cover)
                  : null,
            ),
            alignment: Alignment.center,
            child: url == null || url.isEmpty
                ? Text(
                    (user.displayName.isNotEmpty
                            ? user.displayName
                            : user.username)
                        .characters
                        .first
                        .toUpperCase(),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 34,
                      fontWeight: FontWeight.w800,
                    ),
                  )
                : null,
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: Colors.black54,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              user.username,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 14),
            ),
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}

/// Sky, ground and the world's edge for a template, seen from the camera.
class RealmGroundPainter extends CustomPainter {
  RealmGroundPainter({
    required this.cam,
    required this.palette,
    required this.template,
    required this.radius,
  });
  final MirrorCamera cam;
  final MirrorPalette palette;
  final String template;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final horizon = size.height * kHorizon;
    final sky = Rect.fromLTWH(0, 0, size.width, horizon + 1);
    canvas.drawRect(
      sky,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [palette.skyTop, palette.skyBottom],
        ).createShader(sky),
    );
    if (template == 'space') _stars(canvas, size, size.height);
    final ground = Rect.fromLTWH(0, horizon, size.width, size.height - horizon);
    final groundColour = switch (template) {
      'island' => const Color(0xFF1B6C9C), // the sea, beyond the sand
      'space' => const Color(0xFF07060E),
      _ => palette.floor,
    };
    canvas.drawRect(
      ground,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.lerp(palette.skyBottom, groundColour, 0.6)!,
            groundColour,
          ],
        ).createShader(ground),
    );
    // The walkable area: sand for the island, a platform in space, grass
    // or stone elsewhere, drawn as a ring of points on the ground.
    final fill = switch (template) {
      'island' => const Color(0xFFE8CF95),
      'space' => const Color(0xFF2A2440),
      'arena' => const Color(0xFFB56E4B),
      'town' => const Color(0xFF6E6A7C),
      _ => const Color(0xFF3E8E4E),
    };
    final path = Path();
    var started = false;
    for (var i = 0; i <= 72; i++) {
      final a = i / 72 * 2 * math.pi;
      final p = projectPoint(
        Vector3(math.sin(a) * radius, kGround, math.cos(a) * radius),
        cam,
        size,
        horizon: kHorizon,
      );
      if (p == null) {
        started = false;
        continue;
      }
      if (!started) {
        path.moveTo(p.dx, p.dy);
        started = true;
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    // Inside the world the whole ground is the walkable colour; from far
    // away the ring outline shows the edge.
    final inside = math.sqrt(cam.x * cam.x + cam.z * cam.z) < radius;
    if (inside) {
      canvas.drawRect(
        Rect.fromLTWH(0, horizon + 18, size.width, size.height - horizon),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [fill.withValues(alpha: 0.55), fill],
          ).createShader(ground),
      );
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = palette.accent.withValues(alpha: 0.7),
    );
    // A light grid so walking feels like moving.
    final line = Paint()
      ..color = Colors.white.withValues(alpha: 0.08)
      ..strokeWidth = 1;
    for (var g = -radius; g <= radius; g += radius / 4) {
      _line(
        canvas,
        size,
        Vector3(g, kGround, -radius),
        Vector3(g, kGround, radius),
        line,
      );
      _line(
        canvas,
        size,
        Vector3(-radius, kGround, g),
        Vector3(radius, kGround, g),
        line,
      );
    }
  }

  void _stars(Canvas canvas, Size size, double h) {
    final star = Paint()..color = Colors.white.withValues(alpha: 0.75);
    final rnd = math.Random(11);
    for (var i = 0; i < 80; i++) {
      final a = rnd.nextDouble() * 2 * math.pi;
      final y = rnd.nextDouble() * h * kHorizon;
      final x =
          ((a - cam.yaw) % (2 * math.pi)) / (2 * math.pi) * size.width * 4 -
          size.width * 1.5;
      if (x < 0 || x > size.width) continue;
      canvas.drawCircle(Offset(x, y), rnd.nextDouble() * 1.4 + 0.3, star);
    }
  }

  void _line(Canvas canvas, Size size, Vector3 a, Vector3 b, Paint p) {
    const steps = 10;
    Offset? prev;
    for (var i = 0; i <= steps; i++) {
      final pt = projectPoint(
        a + (b - a) * (i / steps),
        cam,
        size,
        horizon: kHorizon,
      );
      if (pt != null && prev != null) canvas.drawLine(prev, pt, p);
      prev = pt;
    }
  }

  @override
  bool shouldRepaint(covariant RealmGroundPainter old) =>
      old.cam.x != cam.x ||
      old.cam.z != cam.z ||
      old.cam.yaw != cam.yaw ||
      old.template != template ||
      old.palette != palette;
}

/// The world seen from above: the 2D view, and the editor's map.
class RealmMapPainter extends CustomPainter {
  RealmMapPainter({
    required this.radius,
    required this.palette,
    required this.template,
    this.me,
    this.players = const [],
  });
  final double radius;
  final MirrorPalette palette;
  final String template;
  final MirrorCamera? me;
  final List<RealmPlayer> players;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final scale = (math.min(size.width, size.height) / 2 - 6) / radius;
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..color = template == 'island'
            ? const Color(0xFF1B6C9C)
            : palette.skyTop,
    );
    final fill = switch (template) {
      'island' => const Color(0xFFE8CF95),
      'space' => const Color(0xFF2A2440),
      'arena' => const Color(0xFFB56E4B),
      'town' => const Color(0xFF6E6A7C),
      _ => const Color(0xFF3E8E4E),
    };
    canvas.drawCircle(c, radius * scale, Paint()..color = fill);
    canvas.drawCircle(
      c,
      radius * scale,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = palette.accent,
    );
    for (final p in players) {
      canvas.drawCircle(
        c + Offset(p.x, -p.z) * scale,
        7,
        Paint()..color = Colors.white,
      );
    }
    final m = me;
    if (m != null) {
      final at = c + Offset(m.x, -m.z) * scale;
      final dir = Offset(math.sin(m.yaw), -math.cos(m.yaw));
      final side = Offset(-dir.dy, dir.dx);
      final tri = Path()
        ..moveTo(at.dx + dir.dx * 14, at.dy + dir.dy * 14)
        ..lineTo(
          at.dx - dir.dx * 8 + side.dx * 8,
          at.dy - dir.dy * 8 + side.dy * 8,
        )
        ..lineTo(
          at.dx - dir.dx * 8 - side.dx * 8,
          at.dy - dir.dy * 8 - side.dy * 8,
        )
        ..close();
      canvas.drawPath(tri, Paint()..color = palette.accent);
      canvas.drawPath(
        tri,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Colors.white,
      );
    }
  }

  @override
  bool shouldRepaint(covariant RealmMapPainter old) => true;
}

/// World point → map point, and back, for a map of [size].
Offset realmToMap(double x, double z, Size size, double radius) {
  final scale = (math.min(size.width, size.height) / 2 - 6) / radius;
  return size.center(Offset.zero) + Offset(x, -z) * scale;
}

(double, double) realmFromMap(Offset p, Size size, double radius) {
  final scale = (math.min(size.width, size.height) / 2 - 6) / radius;
  final d = (p - size.center(Offset.zero)) / scale;
  var x = d.dx, z = -d.dy;
  final r = math.sqrt(x * x + z * z);
  if (r > radius) {
    x *= radius / r;
    z *= radius / r;
  }
  return (x, z);
}
