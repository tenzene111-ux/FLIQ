import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:vector_math/vector_math_64.dart' show Vector3;

import '../../core/models/mirror.dart';
import 'mirror_engine.dart';

/// A creator's space in 3D. Drag sideways to look around, up and down (or
/// pinch) to walk, tap something to go to it. Only panels in view are built,
/// and nothing redraws while you're not touching it.
class Mirror3DView extends StatefulWidget {
  const Mirror3DView({super.key, required this.space, required this.onOpen});
  final MirrorSpace space;
  final ValueChanged<MirrorObject> onOpen;

  @override
  State<Mirror3DView> createState() => Mirror3DViewState();
}

class Mirror3DViewState extends State<Mirror3DView>
    with SingleTickerProviderStateMixin {
  late MirrorCamera _cam = startCamera(widget.space.template);
  late List<Placement> _places = layout(
    widget.space.template,
    widget.space.objects.length,
  );
  late final AnimationController _fly = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  )..addListener(_flyStep);
  MirrorCamera? _from;
  MirrorCamera? _to;
  int? _focused;
  double _lastScale = 1;

  MirrorCamera get camera => _cam;
  int? get focused => _focused;

  @override
  void didUpdateWidget(covariant Mirror3DView old) {
    super.didUpdateWidget(old);
    if (old.space != widget.space) {
      _places = layout(widget.space.template, widget.space.objects.length);
      _cam = startCamera(widget.space.template);
      _focused = null;
    }
  }

  @override
  void dispose() {
    _fly.dispose();
    super.dispose();
  }

  double get _limit => spaceRadius(widget.space.template) * 0.9;

  void _flyStep() {
    final a = _from, b = _to;
    if (a == null || b == null) return;
    final t = Curves.easeInOut.transform(_fly.value);
    setState(() {
      _cam = MirrorCamera(
        x: a.x + (b.x - a.x) * t,
        z: a.z + (b.z - a.z) * t,
        yaw: a.yaw + turnBetween(a.yaw, b.yaw) * t,
      );
    });
  }

  /// Glides to stand in front of thing [i].
  void flyTo(int i) {
    if (i < 0 || i >= _places.length) return;
    _from = _cam;
    _to = standInFront(_places[i], _limit);
    setState(() => _focused = i);
    _fly.forward(from: 0);
  }

  /// Goes to the next (or previous) thing in the space, for a guided tour.
  void step(int by) {
    final n = _places.length;
    if (n == 0) return;
    flyTo((((_focused ?? -1) + by) % n + n) % n);
  }

  void _tap(int i) {
    if (_focused == i && !_fly.isAnimating) {
      widget.onOpen(widget.space.objects[i]);
    } else {
      flyTo(i);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = paletteOf(widget.space.theme);
    return LayoutBuilder(
      builder: (context, box) {
        final size = Size(box.maxWidth, box.maxHeight);
        final drawn = projectAll(_places, _cam, size);
        return GestureDetector(
          key: const Key('mirror_3d'),
          behavior: HitTestBehavior.opaque,
          onScaleStart: (_) {
            _fly.stop();
            _lastScale = 1;
          },
          onScaleUpdate: (d) {
            setState(() {
              var cam = _cam.copyWith(
                yaw: _cam.yaw - d.focalPointDelta.dx * 0.006,
              );
              cam = cam.walk(d.focalPointDelta.dy * 2.2, limit: _limit);
              if (d.pointerCount > 1) {
                cam = cam.walk((d.scale - _lastScale) * 900, limit: _limit);
                _lastScale = d.scale;
              }
              _cam = cam;
            });
          },
          child: Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              Positioned.fill(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _WorldPainter(
                      cam: _cam,
                      palette: palette,
                      template: widget.space.template,
                    ),
                  ),
                ),
              ),
              for (final p in drawn)
                Positioned(
                  left: 0,
                  top: 0,
                  child: Transform(
                    transform: p.matrix,
                    child: GestureDetector(
                      onTap: () => _tap(p.index),
                      child: RepaintBoundary(
                        child: MirrorPanel(
                          key: Key(
                            'mirror_obj_${widget.space.objects[p.index].id}',
                          ),
                          object: widget.space.objects[p.index],
                          width: _places[p.index].width,
                          height: _places[p.index].height,
                          accent: palette.accent,
                          centre: p.index == 0,
                          focused: _focused == p.index,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// One thing in a space: a framed picture with its name.
class MirrorPanel extends StatelessWidget {
  const MirrorPanel({
    super.key,
    required this.object,
    required this.width,
    required this.height,
    required this.accent,
    this.centre = false,
    this.focused = false,
  });
  final MirrorObject object;
  final double width, height;
  final Color accent;
  final bool centre;
  final bool focused;

  static IconData iconOf(String kind) => switch (kind) {
    'collection' => Icons.collections_bookmark_rounded,
    'project' => Icons.groups_2_rounded,
    'community' => Icons.forum_rounded,
    _ => Icons.play_arrow_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final o = object;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: const Color(0xFF15121F),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: focused
              ? Colors.white
              : accent.withValues(alpha: centre ? 0.95 : 0.6),
          width: centre || focused ? 4 : 2,
        ),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: 0.35),
            blurRadius: centre ? 30 : 16,
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (o.imageUrl != null)
            Image.network(
              o.imageUrl!,
              fit: BoxFit.cover,
              // Small images keep memory low on phones.
              cacheWidth: 360,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            )
          else
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    accent.withValues(alpha: 0.55),
                    const Color(0xFF15121F),
                  ],
                ),
              ),
              child: Center(
                child: Icon(
                  iconOf(o.kind),
                  size: width * 0.3,
                  color: Colors.white70,
                ),
              ),
            ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.center,
                end: Alignment.bottomCenter,
                colors: [Color(0x00000000), Color(0xCC000000)],
              ),
            ),
          ),
          Positioned(
            left: 10,
            top: 10,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(iconOf(o.kind), size: 14, color: Colors.white),
                  const SizedBox(width: 4),
                  Text(
                    mirrorKinds[o.kind] ?? o.kind,
                    style: const TextStyle(color: Colors.white, fontSize: 11),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  o.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: centre ? 18 : 14,
                  ),
                ),
                if (o.subtitle.isNotEmpty)
                  Text(
                    o.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 11),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The sky, the floor and its grid (or stars, in Orbit), seen from the camera.
class _WorldPainter extends CustomPainter {
  _WorldPainter({
    required this.cam,
    required this.palette,
    required this.template,
  });
  final MirrorCamera cam;
  final MirrorPalette palette;
  final String template;

  @override
  void paint(Canvas canvas, Size size) {
    final horizon = size.height * 0.5;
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
    final floor = Rect.fromLTWH(0, horizon, size.width, size.height - horizon);
    canvas.drawRect(
      floor,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.lerp(palette.skyBottom, palette.floor, 0.6)!,
            palette.floor,
          ],
        ).createShader(floor),
    );
    if (template == 'orbit') {
      // Stars fixed to the sky, sliding as you turn.
      final star = Paint()..color = Colors.white.withValues(alpha: 0.7);
      final rnd = math.Random(7);
      for (var i = 0; i < 90; i++) {
        final a = rnd.nextDouble() * 2 * math.pi;
        final h = rnd.nextDouble() * size.height;
        final x =
            ((a - cam.yaw) % (2 * math.pi)) / (2 * math.pi) * size.width * 4 -
            size.width * 1.5;
        if (x < 0 || x > size.width) continue;
        canvas.drawCircle(Offset(x, h), rnd.nextDouble() * 1.4 + 0.3, star);
      }
      return;
    }
    // A floor grid on the ground (y = 300 below eye level).
    final line = Paint()
      ..color = palette.accent.withValues(alpha: 0.18)
      ..strokeWidth = 1;
    const y = 300.0;
    final r = spaceRadius(template);
    for (var g = -r; g <= r; g += r / 5) {
      _line(canvas, size, Vector3(g, y, -r), Vector3(g, y, r), line);
      _line(canvas, size, Vector3(-r, y, g), Vector3(r, y, g), line);
    }
  }

  void _line(Canvas canvas, Size size, Vector3 a, Vector3 b, Paint p) {
    // Cut the line where it passes behind the camera.
    const steps = 12;
    Offset? prev;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final pt = projectPoint(a + (b - a) * t, cam, size);
      if (pt != null && prev != null) canvas.drawLine(prev, pt, p);
      prev = pt;
    }
  }

  @override
  bool shouldRepaint(covariant _WorldPainter old) =>
      old.cam.x != cam.x ||
      old.cam.z != cam.z ||
      old.cam.yaw != cam.yaw ||
      old.palette != palette ||
      old.template != template;
}
