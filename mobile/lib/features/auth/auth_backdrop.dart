import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';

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
        // Faint glows in the corners, like the website's sign-in page.
        _glow(const Alignment(-1, -1), FliqColors.purple, 0.16),
        _glow(const Alignment(1, -0.7), FliqColors.cyan, 0.08),
        _glow(const Alignment(0, 1.1), FliqColors.magenta, 0.1),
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

/// A form field with its label above it, as on the website.
class LabeledField extends StatelessWidget {
  const LabeledField({
    super.key,
    required this.label,
    required this.field,
    this.trailing,
  });

  final String label;
  final Widget field;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    color: FliqColors.muted,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
        field,
      ],
    );
  }
}

/// The heading above the sign-in and sign-up forms.
class AuthHeading extends StatelessWidget {
  const AuthHeading({super.key, required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const FliqLogo(size: 30),
        const SizedBox(height: 32),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 30,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: const TextStyle(color: FliqColors.muted, fontSize: 15),
        ),
      ],
    );
  }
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
