import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../../core/location/spot_location.dart';
import '../../core/models/spot.dart';
import '../../core/ui/fliq_theme.dart';
import 'spot_screen.dart' show compassWord;

/// SPOT's camera view: hold the phone up and spots float in the direction
/// they are, using the phone's compass and GPS. It works on any phone with a
/// compass, without needing AR support.
class SpotArScreen extends StatefulWidget {
  const SpotArScreen({
    super.key,
    required this.spots,
    required this.onOpen,
    this.useCamera = true,
  });
  final List<Spot> spots;
  final Future<void> Function(Spot) onOpen;

  /// Off in tests, which have no camera.
  final bool useCamera;

  @override
  State<SpotArScreen> createState() => _SpotArScreenState();
}

class _SpotArScreenState extends State<SpotArScreen> {
  CameraController? _camera;
  StreamSubscription<double>? _headingSub;
  double? _heading;
  String? _cameraProblem;

  @override
  void initState() {
    super.initState();
    _headingSub = SpotLocator.instance.heading().listen((h) {
      if (mounted) setState(() => _heading = h);
    });
    if (widget.useCamera) _startCamera();
  }

  Future<void> _startCamera() async {
    try {
      final cams = await availableCameras();
      final back = cams.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cams.first,
      );
      final c = CameraController(
        back,
        ResolutionPreset.medium,
        enableAudio: false,
      );
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        return;
      }
      setState(() => _camera = c);
    } catch (_) {
      if (mounted)
        setState(
          () => _cameraProblem = "The camera isn't available, so spots show on a plain background.",
        );
    }
  }

  @override
  void dispose() {
    _headingSub?.cancel();
    _camera?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cam = _camera;
    final spots = widget.spots.where((s) => s.bearing != null).toList();
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black54,
        title: Text(
          _heading == null ? 'Camera view' : 'Facing ${compassWord(_heading!)}',
        ),
      ),
      body: LayoutBuilder(
        builder: (context, box) {
          final h = _heading;
          final markers = <Widget>[];
          var left = 0, right = 0;
          if (h != null) {
            // Farther spots sit higher and smaller, like they're further off.
            final sorted = [...spots]
              ..sort((a, b) => (b.distanceM ?? 0).compareTo(a.distanceM ?? 0));
            for (final s in sorted) {
              final x = markerX(
                bearing: s.bearing!,
                heading: h,
                width: box.maxWidth,
              );
              if (x == null) {
                turnTo(s.bearing!, h) < 0 ? left++ : right++;
                continue;
              }
              final far = ((s.distanceM ?? 0) / 1500).clamp(0.0, 1.0);
              final y = box.maxHeight * (0.62 - far * 0.35);
              final scale = 1.0 - far * 0.4;
              markers.add(
                Positioned(
                  left: x - 70,
                  top: y,
                  width: 140,
                  child: Transform.scale(
                    scale: scale,
                    child: _Marker(spot: s, onTap: () => widget.onOpen(s)),
                  ),
                ),
              );
            }
          }
          return Stack(
            fit: StackFit.expand,
            children: [
              if (cam != null && cam.value.isInitialized)
                FittedBox(
                  fit: BoxFit.cover,
                  child: SizedBox(
                    width: cam.value.previewSize?.height ?? box.maxWidth,
                    height: cam.value.previewSize?.width ?? box.maxHeight,
                    child: CameraPreview(cam),
                  ),
                )
              else
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xFF0B0B2A), Color(0xFF050509)],
                    ),
                  ),
                ),
              ...markers,
              if (left > 0)
                Positioned(
                  left: 8,
                  top: box.maxHeight / 2,
                  child: _Side(count: left, left: true),
                ),
              if (right > 0)
                Positioned(
                  right: 8,
                  top: box.maxHeight / 2,
                  child: _Side(count: right, left: false),
                ),
              Positioned(
                left: 16,
                right: 16,
                bottom: 24,
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    h == null
                        ? 'Finding your direction… Move the phone in a figure 8 if it takes long.'
                        : spots.isEmpty
                        ? 'No spots around here yet.'
                        : _cameraProblem ?? 'Hold your phone up and turn around. Tap a spot to see it. Positions are rough on purpose.',
                    key: const Key('spot_ar_hint'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Marker extends StatelessWidget {
  const _Marker({required this.spot, required this.onTap});
  final Spot spot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = spot;
    return GestureDetector(
      key: Key('spot_ar_${s.code}'),
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              gradient: s.canOpen || s.isOpen ? FliqColors.brandGradient : null,
              color: s.canOpen || s.isOpen
                  ? null
                  : Colors.black.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white24),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  s.isOpen
                      ? (s.isVideo
                            ? Icons.play_arrow_rounded
                            : Icons.chat_bubble_outline)
                      : Icons.lock_outline_rounded,
                  size: 16,
                  color: Colors.white,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    s.mine ? 'Your spot' : '@${s.owner?.username ?? 'spot'}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            s.distance ?? '',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              shadows: [Shadow(blurRadius: 4)],
            ),
          ),
          const Icon(
            Icons.arrow_drop_down_rounded,
            color: Colors.white,
            size: 28,
          ),
        ],
      ),
    );
  }
}

class _Side extends StatelessWidget {
  const _Side({required this.count, required this.left});
  final int count;
  final bool left;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    decoration: BoxDecoration(
      color: Colors.black54,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (left) const Icon(Icons.chevron_left_rounded, color: Colors.white),
        Text('$count', style: const TextStyle(color: Colors.white)),
        if (!left) const Icon(Icons.chevron_right_rounded, color: Colors.white),
      ],
    ),
  );
}
