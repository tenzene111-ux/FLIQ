import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/ui/fliq_theme.dart';

/// The sign-in screens' background: soft colour glows on black.
class AuthBackdrop extends StatelessWidget {
  const AuthBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: FliqColors.background),
        _glow(const Alignment(-0.9, -0.95), FliqColors.purple, 0.45),
        _glow(const Alignment(1, -0.45), FliqColors.pink, 0.32),
        _glow(const Alignment(-0.3, 0.35), FliqColors.magenta, 0.18),
        child,
      ],
    );
  }

  Widget _glow(Alignment at, Color color, double strength) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: RadialGradient(
        center: at,
        radius: 0.9,
        colors: [
          color.withValues(alpha: strength),
          Colors.transparent,
        ],
      ),
    ),
  );
}

/// Short lines about FLIQ that rotate above the sign-in form.
class TaglineCarousel extends StatefulWidget {
  const TaglineCarousel({super.key});

  static const lines = [
    (
      Icons.play_circle_fill_rounded,
      'Watch',
      'Endless short videos picked for you.',
    ),
    (Icons.videocam_rounded, 'Create', 'Film, edit and share in seconds.'),
    (
      Icons.sensors_rounded,
      'Go LIVE',
      'Stream, battle and get gifts from fans.',
    ),
  ];

  @override
  State<TaglineCarousel> createState() => _TaglineCarouselState();
}

class _TaglineCarouselState extends State<TaglineCarousel> {
  int _i = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (mounted) setState(() => _i = (_i + 1) % TaglineCarousel.lines.length);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (icon, title, line) = TaglineCarousel.lines[_i];
    return Column(
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 350),
            transitionBuilder: (child, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(
                position: Tween(
                  begin: const Offset(0, 0.25),
                  end: Offset.zero,
                ).animate(a),
                child: child,
              ),
            ),
            child: Column(
              key: ValueKey(_i),
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 18, color: FliqColors.magenta),
                    const SizedBox(width: 6),
                    Text(
                      title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  line,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: FliqColors.muted),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var k = 0; k < TaglineCarousel.lines.length; k++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: k == _i ? 18 : 6,
                height: 6,
                decoration: BoxDecoration(
                  color: k == _i ? FliqColors.magenta : FliqColors.border,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
