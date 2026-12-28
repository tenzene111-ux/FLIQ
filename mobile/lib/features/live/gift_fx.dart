import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';
import 'package:video_player/video_player.dart';

import '../../core/models/live.dart';
import '../feed/format.dart';
import 'gift_video.dart';

/// TikTok-style gift effects for a LIVE room, the same as the website's:
///  - every gift slides in at the left with the sender's photo, and repeats
///    from one person stack into a combo (x2, x3 ...);
///  - medium gifts (tier 2) also pop up over the video;
///  - large and legendary gifts (tiers 3 and 4) fill the screen one at a
///    time, with sound, and a card saying who sent them.
/// The banner and the card both show the coins the gift is worth.
/// A gift with a Lottie file plays it, and a large or legendary gift can have
/// a transparent video instead (gift_video.dart); without a file, a built-in
/// effect for its tier plays.
class GiftFxController extends ChangeNotifier {
  GiftFxController({this.reduceMotion = false});

  /// Only the side banners, no big effects (the phone's "reduce motion").
  bool reduceMotion;

  static const laneTime = Duration(seconds: 3);
  static const maxLanes = 2;

  static Duration durationFor(int tier) => switch (tier) {
    4 => const Duration(milliseconds: 5500),
    3 => const Duration(milliseconds: 3500),
    2 => const Duration(milliseconds: 2200),
    _ => const Duration(milliseconds: 1500),
  };

  /// The longest a gift video may hold the screen, loading included.
  static const videoLimit = Duration(seconds: 30);

  final List<GiftLane> lanes = [];
  final List<LiveChatEvent> _queue = [];
  LiveChatEvent? medium;
  LiveChatEvent? fullScreen;
  Timer? _mediumTimer;
  Timer? _fullTimer;
  bool _disposed = false;

  void push(LiveChatEvent e) {
    if (e.type != 'gift' || _disposed) return;
    final key = '${e.userId}:${e.giftId ?? e.giftName}';
    final qty = math.max(1, e.quantity);
    final same = lanes.where((l) => l.key == key).firstOrNull;
    if (same != null) {
      same
        ..count += qty
        ..coins += e.giftCoins ?? 0
        ..bump += 1;
      _expireLater(same);
    } else {
      final lane = GiftLane(key: key, event: e, count: qty);
      lanes.add(lane);
      _expireLater(lane);
      if (lanes.length > maxLanes) lanes.removeAt(0).timer?.cancel();
    }

    if (!reduceMotion) {
      if (e.giftTier == 2) {
        medium = e;
        _mediumTimer?.cancel();
        _mediumTimer = Timer(durationFor(2), () {
          medium = null;
          _notify();
        });
      } else if (e.giftTier >= 3) {
        if (fullScreen == null) {
          _showFullScreen(e);
        } else {
          _queue.add(e);
        }
      }
    }
    _notify();
  }

  void _showFullScreen(LiveChatEvent e) {
    fullScreen = e;
    _endAfter(
      e,
      isGiftVideo(e.giftAnimationUrl)
          ? videoLimit
          : durationFor(e.giftTier) + const Duration(milliseconds: 250),
    );
  }

  void _endAfter(LiveChatEvent e, Duration time) {
    _fullTimer?.cancel();
    _fullTimer = Timer(time, () => endFullScreen(e));
  }

  /// [e]'s gift video can't play, so its built-in effect starts now.
  void videoFailed(LiveChatEvent e) {
    if (_disposed || !identical(fullScreen, e)) return;
    _endAfter(e, durationFor(e.giftTier) + const Duration(milliseconds: 250));
  }

  /// Takes [e] off the screen and plays the next gift waiting.
  void endFullScreen(LiveChatEvent e) {
    if (_disposed || !identical(fullScreen, e)) return;
    _fullTimer?.cancel();
    fullScreen = null;
    if (_queue.isNotEmpty) _showFullScreen(_queue.removeAt(0));
    _notify();
  }

  void _expireLater(GiftLane lane) {
    lane.timer?.cancel();
    lane.timer = Timer(laneTime, () {
      lanes.remove(lane);
      _notify();
    });
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final l in lanes) {
      l.timer?.cancel();
    }
    _mediumTimer?.cancel();
    _fullTimer?.cancel();
    super.dispose();
  }
}

class GiftLane {
  GiftLane({required this.key, required this.event, required this.count});

  final String key;
  final LiveChatEvent event;
  int count;

  /// Coins of every gift in this combo; 0 when the server didn't say.
  late int coins = event.giftCoins ?? 0;
  int bump = 0;
  Timer? timer;
}

/// A gold coin and an exact number of coins.
class CoinAmount extends StatelessWidget {
  const CoinAmount(this.coins, {super.key, this.size = 13});

  final int coins;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.monetization_on,
          size: size + 2,
          color: const Color(0xFFFFD54F),
        ),
        const SizedBox(width: 3),
        Text(
          formatCoins(coins),
          style: TextStyle(
            fontSize: size,
            fontWeight: FontWeight.w800,
            color: const Color(0xFFFFD54F),
          ),
        ),
      ],
    );
  }
}

/// Draws the gift effects over the LIVE video. Put it on top in a Stack;
/// it never takes taps.
class GiftFxLayer extends StatelessWidget {
  const GiftFxLayer({super.key, required this.controller});

  final GiftFxController controller;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final medium = controller.medium;
          final full = controller.fullScreen;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (medium != null)
                Align(
                  alignment: const Alignment(0, -0.25),
                  child: _MediumEffect(key: ValueKey(medium.id), event: medium),
                ),
              if (full != null)
                _FullScreenEffect(
                  key: ValueKey(full.id),
                  event: full,
                  controller: controller,
                ),
              // Above the full-screen effect, so a big gift never hides who sent
              // the others.
              Positioned(
                left: 8,
                top: MediaQuery.sizeOf(context).height * 0.36,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final l in controller.lanes)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _LaneBanner(key: ValueKey(l.key), lane: l),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _GiftIcon extends StatelessWidget {
  const _GiftIcon({super.key, required this.event, required this.size});

  final LiveChatEvent event;
  final double size;

  @override
  Widget build(BuildContext context) {
    final emoji = Text(
      event.giftEmoji ?? '🎁',
      style: TextStyle(fontSize: size * 0.8, height: 1),
    );
    final url = event.giftIconUrl;
    if (url == null) return emoji;
    return Image.network(
      url,
      width: size,
      height: size,
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) => emoji,
    );
  }
}

class _LaneBanner extends StatelessWidget {
  const _LaneBanner({super.key, required this.lane});

  final GiftLane lane;

  @override
  Widget build(BuildContext context) {
    final e = lane.event;
    final fancy = e.giftTier >= 2;
    final avatarUrl = e.avatarUrl;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: -1, end: 0),
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOut,
      builder: (context, t, child) => FractionalTranslation(
        translation: Offset(t * 1.1, 0),
        child: Opacity(opacity: 1 + t, child: child),
      ),
      child: Container(
        key: const Key('gift_lane'),
        padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(40),
          color: fancy ? null : Colors.black.withValues(alpha: 0.55),
          gradient: fancy
              ? LinearGradient(
                  colors: [
                    const Color(0xFFEC4899).withValues(alpha: 0.85),
                    const Color(0xFF7C3AED).withValues(alpha: 0.6),
                  ],
                )
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(
              radius: 16,
              backgroundColor: Colors.white24,
              backgroundImage: avatarUrl != null
                  ? NetworkImage(avatarUrl)
                  : null,
              child: avatarUrl == null
                  ? Text(
                      e.username.isEmpty ? '?' : e.username[0].toUpperCase(),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    )
                  : null,
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 120),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    e.username,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    'sent ${e.giftName ?? 'a gift'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                  if (lane.coins > 0)
                    CoinAmount(
                      lane.coins,
                      key: const Key('gift_lane_coins'),
                      size: 12,
                    ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            _GiftIcon(event: e, size: 34),
            const SizedBox(width: 6),
            // Re-keyed on every repeat so the number bumps.
            TweenAnimationBuilder<double>(
              key: ValueKey(lane.bump),
              tween: Tween(begin: 1.6, end: 1),
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut,
              builder: (context, s, child) =>
                  Transform.scale(scale: s, child: child),
              child: Text(
                'x${lane.count}',
                key: const Key('gift_combo'),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                  fontStyle: FontStyle.italic,
                  color: Color(0xFFFCD34D),
                  shadows: [Shadow(blurRadius: 4, color: Colors.black54)],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Plays a Lottie file once, or [fallback] if it can't be loaded.
class _LottieOrFallback extends StatelessWidget {
  const _LottieOrFallback({
    required this.url,
    required this.fallback,
    this.fit = BoxFit.contain,
  });

  final String? url;
  final Widget fallback;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final src = url;
    if (src == null) return fallback;
    return Lottie.network(
      src,
      repeat: false,
      fit: fit,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}

class _MediumEffect extends StatelessWidget {
  const _MediumEffect({super.key, required this.event});

  final LiveChatEvent event;

  @override
  Widget build(BuildContext context) {
    final size = math.min(MediaQuery.sizeOf(context).width * 0.6, 320.0);
    return SizedBox(
      key: const Key('gift_medium'),
      width: size,
      height: size,
      child: _LottieOrFallback(
        url: event.giftAnimationUrl,
        fallback: _BuiltInEffect(
          event: event,
          duration: GiftFxController.durationFor(2),
          iconSize: 120,
          sparkles: 8,
          spread: 110,
          flyIn: false,
        ),
      ),
    );
  }
}

class _FullScreenEffect extends StatefulWidget {
  const _FullScreenEffect({
    super.key,
    required this.event,
    required this.controller,
  });

  final LiveChatEvent event;
  final GiftFxController controller;

  @override
  State<_FullScreenEffect> createState() => _FullScreenEffectState();
}

class _FullScreenEffectState extends State<_FullScreenEffect>
    with SingleTickerProviderStateMixin {
  late final AnimationController _glow = AnimationController(
    vsync: this,
    duration: GiftFxController.durationFor(widget.event.giftTier),
  );
  VideoPlayerController? _sound;

  /// Playing a transparent video, which brings its own light.
  late bool _video = isGiftVideo(widget.event.giftAnimationUrl);
  bool _videoStarted = false;

  @override
  void initState() {
    super.initState();
    if (!_video) _startEffect();
  }

  void _startEffect() {
    _glow.forward();
    _playSound();
  }

  void _videoFailed() {
    setState(() => _video = false);
    _startEffect();
    widget.controller.videoFailed(widget.event);
  }

  void _playSound() {
    final url = widget.event.giftSoundUrl;
    if (url != null) {
      // video_player plays plain audio files too, so no extra plugin.
      final sound = VideoPlayerController.networkUrl(Uri.parse(url));
      _sound = sound;
      sound.initialize().then((_) => sound.play()).catchError((_) {});
    }
  }

  @override
  void dispose() {
    _glow.dispose();
    _sound?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.event;
    final legendary = e.giftTier >= 4;
    final duration = GiftFxController.durationFor(e.giftTier);
    if (_video) {
      return Stack(
        key: const Key('gift_fullscreen'),
        fit: StackFit.expand,
        children: [
          GiftVideo(
            url: e.giftAnimationUrl!,
            onStart: () {
              _playSound();
              setState(() => _videoStarted = true);
            },
            onDone: () => widget.controller.endFullScreen(e),
            onFail: _videoFailed,
          ),
          // While the video loads, the gift itself waits under the card, so
          // something shows right away on a slow connection.
          if (!_videoStarted)
            Center(
              child: _GiftIcon(
                key: const Key('gift_loading'),
                event: e,
                size: 120,
              ),
            ),
          Align(
            alignment: const Alignment(0, -0.6),
            child: _SenderCard(event: e, duration: duration),
          ),
        ],
      );
    }
    return Stack(
      key: const Key('gift_fullscreen'),
      fit: StackFit.expand,
      children: [
        AnimatedBuilder(
          animation: _glow,
          builder: (context, _) {
            final v = _glow.value;
            final strength = v < 0.3
                ? v / 0.3
                : v > 0.75
                ? (1 - v) / 0.25
                : 1.0;
            return DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0, -0.1),
                  radius: 0.9,
                  colors: legendary
                      ? [
                          const Color(0xFFFBBF24)
                              .withValues(alpha: 0.55 * strength),
                          const Color(0xFFEC4899)
                              .withValues(alpha: 0.25 * strength),
                          Colors.transparent,
                        ]
                      : [
                          const Color(0xFFEC4899)
                              .withValues(alpha: 0.4 * strength),
                          Colors.transparent,
                        ],
                ),
              ),
            );
          },
        ),
        _LottieOrFallback(
          url: isGiftVideo(e.giftAnimationUrl) ? null : e.giftAnimationUrl,
          fit: BoxFit.cover,
          fallback: _BuiltInEffect(
            event: e,
            duration: duration,
            iconSize: legendary ? 240 : 190,
            sparkles: legendary ? 22 : 12,
            spread: legendary ? 260 : 180,
            flyIn: true,
            sparkle: legendary ? '🌟' : '✨',
          ),
        ),
        Align(
          alignment: const Alignment(0, -0.6),
          child: _SenderCard(event: e, duration: duration),
        ),
      ],
    );
  }
}

class _SenderCard extends StatelessWidget {
  const _SenderCard({required this.event, required this.duration});

  final LiveChatEvent event;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final avatarUrl = event.avatarUrl;
    final coins = event.giftCoins ?? 0;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOutBack,
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0, 1),
        child: Transform.scale(scale: 0.9 + 0.1 * t, child: child),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: const LinearGradient(
            colors: [Color(0xE6FBBF24), Color(0xE6EC4899), Color(0xE67C3AED)],
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: Colors.white30,
              backgroundImage: avatarUrl != null
                  ? NetworkImage(avatarUrl)
                  : null,
              child: avatarUrl == null
                  ? Text(
                      event.username.isEmpty
                          ? '?'
                          : event.username[0].toUpperCase(),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    )
                  : null,
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${event.username} sent ${event.giftName ?? 'a gift'}'
                    '${event.quantity > 1 ? ' x${event.quantity}' : ''}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                      shadows: [Shadow(blurRadius: 4, color: Colors.black45)],
                    ),
                  ),
                  if (coins > 0)
                    Container(
                      key: const Key('gift_card_coins'),
                      margin: const EdgeInsets.only(top: 4),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: CoinAmount(coins, size: 14),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The effect a gift plays before real artwork is uploaded: its icon flies
/// in (or pops) and sparkles burst around it.
class _BuiltInEffect extends StatefulWidget {
  const _BuiltInEffect({
    required this.event,
    required this.duration,
    required this.iconSize,
    required this.sparkles,
    required this.spread,
    required this.flyIn,
    this.sparkle = '✨',
  });

  final LiveChatEvent event;
  final Duration duration;
  final double iconSize;
  final int sparkles;
  final double spread;
  final bool flyIn;
  final String sparkle;

  @override
  State<_BuiltInEffect> createState() => _BuiltInEffectState();
}

class _BuiltInEffectState extends State<_BuiltInEffect>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: widget.duration,
  )..forward();
  final _rand = math.Random();
  late final List<({double angle, double dist, double delay, double size})>
  _parts = List.generate(widget.sparkles, (i) {
    return (
      angle: i / widget.sparkles * math.pi * 2 + _rand.nextDouble() * 0.5,
      dist: widget.spread * (0.5 + _rand.nextDouble() * 0.5),
      delay: _rand.nextDouble() * 0.2,
      size: 18 + _rand.nextDouble() * 22,
    );
  });

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = _c.value;
        final double scale;
        final double dy;
        final double opacity;
        if (widget.flyIn) {
          // Flies up from below, overshoots, settles, then drifts away.
          if (t < 0.3) {
            final p = Curves.easeOutBack.transform(t / 0.3);
            scale = 0.2 + 0.95 * p;
            dy = 300 * (1 - p);
            opacity = (t / 0.3).clamp(0, 1);
          } else if (t < 0.8) {
            scale = 1.05 - 0.05 * ((t - 0.3) / 0.5);
            dy = -10 * ((t - 0.3) / 0.5);
            opacity = 1;
          } else {
            final p = (t - 0.8) / 0.2;
            scale = 1 - 0.4 * p;
            dy = -10 - 200 * p;
            opacity = 1 - p;
          }
        } else {
          // Pops up, holds, fades.
          scale = t < 0.25 ? Curves.easeOutBack.transform(t / 0.25) : 1;
          dy = 0;
          opacity = t > 0.85 ? (1 - t) / 0.15 : 1;
        }
        return Stack(
          alignment: Alignment.center,
          children: [
            for (final p in _parts)
              Builder(
                builder: (context) {
                  final start = 0.25 + p.delay;
                  final k = ((t - start) / 0.4).clamp(0.0, 1.0);
                  if (k <= 0 || k >= 1) return const SizedBox.shrink();
                  return Transform.translate(
                    offset: Offset(
                      math.cos(p.angle) * p.dist * k,
                      math.sin(p.angle) * p.dist * k,
                    ),
                    child: Opacity(
                      opacity: 1 - k,
                      child: Text(
                        widget.sparkle,
                        style: TextStyle(fontSize: p.size * (1 - 0.6 * k)),
                      ),
                    ),
                  );
                },
              ),
            Transform.translate(
              offset: Offset(0, dy),
              child: Opacity(
                opacity: opacity.clamp(0.0, 1.0),
                child: Transform.scale(
                  scale: scale,
                  child: _GiftIcon(event: widget.event, size: widget.iconSize),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
