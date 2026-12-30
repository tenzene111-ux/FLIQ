import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The "Cinema" look: posts stand side by side like screens in a dark
/// theatre. The one in the middle faces you, its neighbours turn away, and
/// each is mirrored in the floor below it.

/// How much of the screen's width one post takes; the rest shows a slice of
/// the posts on either side.
const cinemaFraction = 0.82;

/// The theatre's floor, which reflections fade into.
const cinemaFloor = Color(0xFF07080A);

const cinemaBackdrop = BoxDecoration(
  gradient: RadialGradient(
    center: Alignment(0, -0.35),
    radius: 1.1,
    colors: [Color(0xFF23272B), Color(0xFF101215), cinemaFloor],
    stops: [0, 0.5, 1],
  ),
);

/// Tells a post where it stands: 0 in the middle, 1 one place to the right.
class CinemaSlot extends InheritedWidget {
  const CinemaSlot({
    super.key,
    required this.controller,
    required this.index,
    required this.topInset,
    required super.child,
  });

  final PageController controller;
  final int index;

  /// Room for the header above the post, under the status bar.
  final double topInset;

  static CinemaSlot? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CinemaSlot>();

  double get distance {
    final page = controller.hasClients && controller.position.haveDimensions
        ? controller.page ?? 0
        : controller.initialPage.toDouble();
    return (index - page).clamp(-1.5, 1.5);
  }

  /// Brings this post to the middle.
  void bringForward() => controller.animateToPage(
    index,
    duration: const Duration(milliseconds: 320),
    curve: Curves.easeOutCubic,
  );

  @override
  bool updateShouldNotify(CinemaSlot old) =>
      old.controller != controller ||
      old.index != index ||
      old.topInset != topInset;
}

/// Swipe sideways through posts. Swiping up and down works too, for people
/// used to that; swiping down on the first post calls [onRefresh].
class CinemaPager extends StatefulWidget {
  const CinemaPager({
    super.key,
    required this.controller,
    required this.itemCount,
    required this.itemBuilder,
    required this.onPageChanged,
    this.onRefresh,
    this.topInset = 8,
  });

  /// Must use [cinemaFraction].
  final PageController controller;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final ValueChanged<int> onPageChanged;
  final VoidCallback? onRefresh;
  final double topInset;

  @override
  State<CinemaPager> createState() => _CinemaPagerState();
}

class _CinemaPagerState extends State<CinemaPager> {
  double _dy = 0;

  void _end(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    final up = v < -300 || (v < 300 && _dy < -70);
    final down = v > 300 || (v > -300 && _dy > 70);
    _dy = 0;
    final c = widget.controller;
    if (!c.hasClients || (!up && !down)) return;
    final to = (c.page ?? 0).round() + (up ? 1 : -1);
    if (to < 0) return widget.onRefresh?.call();
    if (to >= widget.itemCount) return;
    c.animateToPage(
      to,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: cinemaBackdrop,
    child: GestureDetector(
      onVerticalDragStart: (_) => _dy = 0,
      onVerticalDragUpdate: (d) => _dy += d.delta.dy,
      onVerticalDragEnd: _end,
      child: PageView.builder(
        controller: widget.controller,
        itemCount: widget.itemCount,
        onPageChanged: widget.onPageChanged,
        itemBuilder: (context, i) {
          final child = widget.itemBuilder(context, i);
          return CinemaSlot(
            key: child.key,
            controller: widget.controller,
            index: i,
            topInset: widget.topInset,
            child: child,
          );
        },
      ),
    ),
  );
}

/// Shows its child only on the post in the middle, fading as it moves off.
class CinemaFade extends StatelessWidget {
  const CinemaFade({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final slot = CinemaSlot.of(context);
    if (slot == null) return child;
    return AnimatedBuilder(
      animation: slot.controller,
      child: child,
      builder: (context, child) {
        final o = (1 - slot.distance.abs() * 2.2).clamp(0.0, 1.0);
        return IgnorePointer(
          ignoring: o < 0.5,
          child: Opacity(opacity: o, child: child),
        );
      },
    );
  }
}

/// A post's screen: rounded, turned away when it isn't in the middle, with
/// [reflection] mirrored below it. Sized to fit the space it's given.
class CinemaScreen extends StatelessWidget {
  const CinemaScreen({
    super.key,
    required this.child,
    required this.reflection,
    this.fill = false,
  });

  final Widget child;
  final Widget reflection;

  /// "Clear display": uses all the height there is, without a reflection.
  final bool fill;

  static const _radius = Radius.circular(30);
  static const _gap = 8.0;
  static const _depth = 0.0009;
  static const _turn = 50 * math.pi / 180;

  @override
  Widget build(BuildContext context) {
    final slot = CinemaSlot.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final page = box.maxWidth;
        final most = slot == null ? page * 0.8 : page * 0.93;
        // Short phones get a narrower screen, so the picture isn't cut much.
        final w = fill ? page * 0.98 : math.min(most, box.maxHeight * 0.75);
        final h = fill ? box.maxHeight : math.min(box.maxHeight, w / 0.5);
        final top = (box.maxHeight - h) / 2;
        final left = (page - w) / 2;
        final stage = Stack(
          clipBehavior: Clip.none,
          children: [
            if (!fill)
              Positioned(
                left: left,
                width: w,
                top: top + h + _gap,
                height: h * 0.45,
                child: IgnorePointer(
                  child: ExcludeSemantics(
                    child: _Reflection(height: h, child: reflection),
                  ),
                ),
              ),
            Positioned(
              left: left,
              width: w,
              top: top,
              height: h,
              child: ClipRRect(
                borderRadius: const BorderRadius.all(_radius),
                child: child,
              ),
            ),
          ],
        );
        if (slot == null) return stage;
        return AnimatedBuilder(
          animation: slot.controller,
          child: stage,
          builder: (context, child) {
            final d = slot.distance;
            // Turning makes a screen narrower: pull it in so its edge stays
            // next to the middle one.
            final a = _turn * d.abs();
            final half =
                w / 2 * math.cos(a) / (1 + _depth * w / 2 * math.sin(a));
            // Never over the name and buttons, which are as wide as the page.
            final edge = math.max(w / 2 + 4, page / 2 - 4);
            final pull = d * (page - edge - half);
            return Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..setEntry(3, 2, _depth)
                ..translateByDouble(-pull, 0, 0, 1)
                ..rotateY(_turn * d),
              child: Stack(
                clipBehavior: Clip.none,
                fit: StackFit.expand,
                children: [
                  child!,
                  if (d.abs() > 0.01)
                    Positioned(
                      left: left,
                      width: w,
                      top: top,
                      height: h,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: const BorderRadius.all(_radius),
                            color: Colors.black.withValues(
                              alpha: (d.abs() * 0.3).clamp(0.0, 0.4),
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
      },
    );
  }
}

class _Reflection extends StatelessWidget {
  const _Reflection({required this.height, required this.child});

  /// The full height of the screen being mirrored.
  final double height;
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRRect(
    // Soft edges would let a thin line of the picture through the shade.
    clipBehavior: Clip.hardEdge,
    borderRadius: const BorderRadius.vertical(top: CinemaScreen._radius),
    child: Stack(
      fit: StackFit.expand,
      children: [
        OverflowBox(
          alignment: Alignment.topCenter,
          minHeight: height,
          maxHeight: height,
          child: Transform.flip(flipY: true, child: child),
        ),
        // Painted over instead of made see-through: much cheaper on a phone.
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                cinemaFloor.withValues(alpha: 0.62),
                cinemaFloor.withValues(alpha: 0.86),
                cinemaFloor,
              ],
              stops: const [0, 0.45, 1],
            ),
          ),
        ),
      ],
    ),
  );
}
