import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../../core/config/app_config.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/video.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../profile/profile_screen.dart';
import 'comments_sheet.dart';
import 'format.dart';
import 'video_preloader.dart';

/// One full-screen post: the looping video (or photo carousel) with the
/// like / comment / share rail and caption on top.
class VideoPage extends StatefulWidget {
  const VideoPage({
    super.key,
    required this.video,
    required this.isActive,
    this.preload = false,
    this.preloader,
  });

  final FliqVideo video;
  final bool isActive;
  final bool preload;

  /// Hands over a player the feed already got ready, if it has one.
  final VideoPreloader<VideoPlayerController>? preloader;

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  VideoPlayerController? _player;
  bool _failed = false;
  bool _userPaused = false;
  final List<_Heart> _hearts = [];
  Offset? _lastDoubleTap;
  bool _wasPlaying = false;
  int _heartSeq = 0;

  // Watch tracking for the For You feed: total seconds watched (loops count).
  DateTime? _activeSince;
  Duration _lastPosition = Duration.zero;
  double _watched = 0;

  FliqVideo get v => widget.video;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(VideoPage old) {
    super.didUpdateWidget(old);
    if (old.isActive != widget.isActive || old.preload != widget.preload)
      _sync();
  }

  @override
  void dispose() {
    _reportView();
    _player?.removeListener(_onTick);
    _player?.dispose();
    super.dispose();
  }

  Future<void> _sync() async {
    if (v.isPhoto || _failed) {
      if (widget.isActive) {
        _activeSince ??= DateTime.now();
      } else {
        _reportView();
      }
      return;
    }
    final wanted = widget.isActive || widget.preload;
    if (wanted && _player == null) await _create();
    final p = _player;
    if (p == null) return;
    if (widget.isActive) {
      _activeSince ??= DateTime.now();
      if (!_userPaused) p.play();
    } else {
      p.pause();
      _reportView();
    }
  }

  Future<void> _create() async {
    final warmed = widget.preloader?.take(v.id);
    final p = warmed != null ? await warmed : await openPlayer(v);
    if (p == null) {
      if (mounted) setState(() => _failed = true);
      return;
    }
    if (!mounted || _player != null) return p.dispose();
    p.addListener(_onTick);
    setState(() => _player = p);
    if (widget.isActive && !_userPaused) p.play();
  }

  void _onTick() {
    final playing = _player?.value.isPlaying ?? false;
    if (playing != _wasPlaying && mounted) {
      setState(() => _wasPlaying = playing); // starts/stops the sound disc
    }
    final pos = _player?.value.position ?? Duration.zero;
    final delta = (pos - _lastPosition).inMilliseconds / 1000;
    if (delta > 0 && delta < 1.5)
      _watched += delta; // skips the jump back when it loops
    _lastPosition = pos;
  }

  void _reportView() {
    final since = _activeSince;
    if (since == null) return;
    _activeSince = null;
    final onScreen = DateTime.now().difference(since).inMilliseconds / 1000;
    if (onScreen < 0.3) return;
    final watched = v.isPhoto ? onScreen : _watched;
    _watched = 0;
    // Quick swipes are reported too: they tell the feed what to show less of.
    context
        .read<FliqApi>()
        .recordView(
          v.id,
          watchSeconds: double.parse(watched.toStringAsFixed(1)),
          completed: watched >= v.duration - 1,
        )
        .catchError((_) {});
  }

  void _togglePause() {
    final p = _player;
    if (p == null) return;
    setState(() => _userPaused = !_userPaused);
    _userPaused ? p.pause() : p.play();
  }

  Future<void> _toggleLike({bool forceLike = false}) async {
    if (forceLike && v.isLiked) return;
    final liked = !v.isLiked;
    setState(() {
      v.isLiked = liked;
      v.likes += liked ? 1 : -1;
    });
    try {
      await context.read<FliqApi>().setLiked(v.id, liked);
    } on ApiException {
      if (!mounted) return;
      setState(() {
        v.isLiked = !liked;
        v.likes += liked ? -1 : 1;
      });
    }
  }

  void _doubleTapLike() {
    _toggleLike(forceLike: true);
    final at =
        _lastDoubleTap ?? (context.size?.center(Offset.zero) ?? Offset.zero);
    // A heart pops where the finger tapped, tilted a little, like TikTok.
    final tilt = ((_heartSeq * 37) % 50 - 25) / 100;
    setState(() => _hearts.add(_Heart(++_heartSeq, at, tilt)));
  }

  Future<void> _follow() async {
    setState(() => v.isFollowingAuthor = true);
    try {
      await context.read<FliqApi>().setFollowing(v.user.username, true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => v.isFollowingAuthor = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _share() async {
    final link = Uri.parse(AppConfig.siteUrl)
        .resolve('/video/${v.id}')
        .toString();
    await SharePlus.instance.share(
      ShareParams(
        text: '${v.caption.isEmpty ? 'Watch this on Fliq' : v.caption}\n$link',
      ),
    );
    if (mounted) context.read<FliqApi>().recordShare(v.id).catchError((_) {});
  }

  void _openComments() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF121212),
      builder: (_) => CommentsSheet(
        video: v,
        onAdded: () => setState(() => v.comments += 1),
      ),
    );
  }

  void _openProfile() {
    _player?.pause();
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => ProfileScreen(username: v.user.username),
          ),
        )
        .then((_) => _sync());
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: _togglePause,
      onDoubleTapDown: (d) => _lastDoubleTap = d.localPosition,
      onDoubleTap: _doubleTapLike,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.black),
          _media(),
          Center(
            child: AnimatedScale(
              scale: _userPaused ? 1 : 1.4,
              duration: const Duration(milliseconds: 160),
              child: AnimatedOpacity(
                opacity: _userPaused ? 1 : 0,
                duration: const Duration(milliseconds: 160),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  size: 84,
                  color: Colors.white70,
                ),
              ),
            ),
          ),
          for (final h in _hearts)
            _HeartBurst(
              key: ValueKey(h.id),
              heart: h,
              onDone: () => setState(() => _hearts.remove(h)),
            ),
          const _BottomShade(),
          Positioned(right: 10, bottom: 24, child: _rail()),
          Positioned(left: 14, right: 84, bottom: 24, child: _caption()),
        ],
      ),
    );
  }

  Widget _media() {
    if (v.isPhoto) {
      return PageView(
        children: [
          for (final url in v.photos) Image.network(url, fit: BoxFit.cover),
        ],
      );
    }
    final p = _player;
    if (p != null && p.value.isInitialized) {
      return FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: p.value.size.width,
          height: p.value.size.height,
          child: VideoPlayer(p),
        ),
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        if (v.thumbnailUrl != null)
          Image.network(
            v.thumbnailUrl!,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const SizedBox(),
          ),
        if (_failed)
          const Center(
            child: Text(
              "Couldn't play this video",
              style: TextStyle(color: Colors.white70),
            ),
          )
        else if (widget.isActive)
          const Center(
            child: CircularProgressIndicator(
              color: Colors.white54,
              strokeWidth: 2,
            ),
          ),
      ],
    );
  }

  Widget _rail() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: _openProfile,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.bottomCenter,
            children: [
              Avatar(url: v.user.avatarUrl, name: v.user.displayName, size: 48),
              if (!v.isFollowingAuthor)
                Positioned(
                  bottom: -10,
                  child: GestureDetector(
                    onTap: _follow,
                    child: Container(
                      width: 20,
                      height: 20,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: FliqColors.brandGradient,
                      ),
                      child: const Icon(
                        Icons.add,
                        size: 14,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        _RailButton(
          icon: Icons.favorite,
          color: v.isLiked ? FliqColors.like : Colors.white,
          label: formatCount(v.likes),
          onTap: _toggleLike,
          popKey: v.isLiked,
        ),
        if (v.allowComments)
          _RailButton(
            icon: Icons.chat_bubble,
            label: formatCount(v.comments),
            onTap: _openComments,
          ),
        _RailButton(
          icon: Icons.reply,
          flip: true,
          label: formatCount(v.shares),
          onTap: _share,
        ),
        const SizedBox(height: 4),
        _SoundDisc(
          avatarUrl: v.user.avatarUrl,
          name: v.user.displayName,
          spinning: _wasPlaying,
        ),
      ],
    );
  }

  Widget _caption() {
    const shadow = [Shadow(blurRadius: 4, color: Colors.black54)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            GestureDetector(
              onTap: _openProfile,
              child: Text(
                '@${v.user.username}',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 16,
                  shadows: shadow,
                ),
              ),
            ),
            if (v.promoted) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text(
                  'PROMOTED',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
        if (v.caption.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            v.caption,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, shadows: shadow),
          ),
        ],
        if (v.soundTitle != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(Icons.music_note, size: 14, color: Colors.white),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  v.soundTitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    shadows: shadow,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _RailButton extends StatelessWidget {
  const _RailButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color = Colors.white,
    this.flip = false,
    this.popKey,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color color;
  final bool flip;

  /// When this changes to true the icon pops (used for likes).
  final bool? popKey;

  @override
  Widget build(BuildContext context) {
    Widget i = Icon(
      icon,
      size: 36,
      color: color,
      shadows: const [Shadow(blurRadius: 6, color: Colors.black45)],
    );
    if (popKey == true) {
      i = TweenAnimationBuilder<double>(
        key: const ValueKey('liked'),
        tween: Tween(begin: 0.6, end: 1),
        duration: const Duration(milliseconds: 380),
        curve: Curves.elasticOut,
        builder: (context, s, child) => Transform.scale(scale: s, child: child),
        child: i,
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Column(
          children: [
            flip ? Transform.flip(flipX: true, child: i) : i,
            const SizedBox(height: 4),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BottomShade extends StatelessWidget {
  const _BottomShade();

  @override
  Widget build(BuildContext context) {
    return const IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: [0.55, 1],
            colors: [Colors.transparent, Colors.black54],
          ),
        ),
      ),
    );
  }
}

class _Heart {
  _Heart(this.id, this.at, this.tilt);
  final int id;
  final Offset at;
  final double tilt;
}

/// The heart that pops where you double-tap, then floats up and fades.
class _HeartBurst extends StatelessWidget {
  const _HeartBurst({super.key, required this.heart, required this.onDone});

  final _Heart heart;
  final VoidCallback onDone;

  static const size = 110.0;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: heart.at.dx - size / 2,
      top: heart.at.dy - size / 2,
      child: IgnorePointer(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 850),
          onEnd: onDone,
          builder: (context, t, child) {
            final scale = t < 0.3
                ? Curves.easeOutBack.transform(t / 0.3) * 1.15
                : 1.15 - 0.15 * ((t - 0.3) / 0.7);
            final rise = t < 0.55 ? 0.0 : -60 * ((t - 0.55) / 0.45);
            final opacity = t < 0.6 ? 1.0 : 1 - (t - 0.6) / 0.4;
            return Transform.translate(
              offset: Offset(0, rise),
              child: Transform.rotate(
                angle: heart.tilt,
                child: Opacity(
                  opacity: opacity.clamp(0.0, 1.0),
                  child: Transform.scale(scale: scale, child: child),
                ),
              ),
            );
          },
          child: ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (r) => const LinearGradient(
              colors: [FliqColors.like, FliqColors.pink],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ).createShader(r),
            child: const Icon(
              Icons.favorite,
              size: size,
              shadows: [Shadow(blurRadius: 12, color: Colors.black38)],
            ),
          ),
        ),
      ),
    );
  }
}

/// The record that spins while the video plays, with the creator's photo.
class _SoundDisc extends StatefulWidget {
  const _SoundDisc({
    required this.avatarUrl,
    required this.name,
    required this.spinning,
  });

  final String? avatarUrl;
  final String name;
  final bool spinning;

  @override
  State<_SoundDisc> createState() => _SoundDiscState();
}

class _SoundDiscState extends State<_SoundDisc>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 5),
  );

  @override
  void initState() {
    super.initState();
    if (widget.spinning) _c.repeat();
  }

  @override
  void didUpdateWidget(_SoundDisc old) {
    super.didUpdateWidget(old);
    if (widget.spinning && !_c.isAnimating) _c.repeat();
    if (!widget.spinning && _c.isAnimating) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RotationTransition(
      turns: _c,
      child: Container(
        width: 46,
        height: 46,
        padding: const EdgeInsets.all(9),
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          gradient: SweepGradient(
            colors: [
              Color(0xFF1A1A22),
              Color(0xFF3A3A44),
              Color(0xFF1A1A22),
              Color(0xFF3A3A44),
              Color(0xFF1A1A22),
            ],
          ),
        ),
        child: Avatar(url: widget.avatarUrl, name: widget.name, size: 28),
      ),
    );
  }
}
