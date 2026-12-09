import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../../core/config/app_config.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/video.dart';
import '../../core/networking/api_exception.dart';
import '../profile/profile_screen.dart';
import 'comments_sheet.dart';
import 'format.dart';

/// One full-screen post: the looping video (or photo carousel) with the
/// like / comment / share rail and caption on top.
class VideoPage extends StatefulWidget {
  const VideoPage({
    super.key,
    required this.video,
    required this.isActive,
    this.preload = false,
  });

  final FliqVideo video;
  final bool isActive;
  final bool preload;

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  VideoPlayerController? _player;
  bool _failed = false;
  bool _userPaused = false;
  bool _showHeart = false;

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
    final url = v.playbackUrl;
    if (url == null) return setState(() => _failed = true);
    var p = VideoPlayerController.networkUrl(Uri.parse(url));
    try {
      await p.initialize();
    } catch (_) {
      await p.dispose();
      // Adaptive stream not ready or unsupported: fall back to the original file.
      if (v.hlsUrl != null && v.videoUrl != null && url != v.videoUrl) {
        p = VideoPlayerController.networkUrl(Uri.parse(v.videoUrl!));
        try {
          await p.initialize();
        } catch (_) {
          await p.dispose();
          if (mounted) setState(() => _failed = true);
          return;
        }
      } else {
        if (mounted) setState(() => _failed = true);
        return;
      }
    }
    if (!mounted) return p.dispose();
    await p.setLooping(true);
    p.addListener(_onTick);
    setState(() => _player = p);
    if (widget.isActive && !_userPaused) p.play();
  }

  void _onTick() {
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
    setState(() => _showHeart = true);
    Future.delayed(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _showHeart = false);
    });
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
      onDoubleTap: _doubleTapLike,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.black),
          _media(),
          if (_userPaused)
            const Center(
              child: Icon(
                Icons.play_arrow_rounded,
                size: 84,
                color: Colors.white70,
              ),
            ),
          if (_showHeart)
            const Center(
              child: Icon(Icons.favorite, size: 110, color: Colors.redAccent),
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
                    child: const CircleAvatar(
                      radius: 10,
                      backgroundColor: Color(0xFFFE2C55),
                      child: Icon(Icons.add, size: 14, color: Colors.white),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        _RailButton(
          icon: Icons.favorite,
          color: v.isLiked ? const Color(0xFFFE2C55) : Colors.white,
          label: formatCount(v.likes),
          onTap: _toggleLike,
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
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color color;
  final bool flip;

  @override
  Widget build(BuildContext context) {
    final i = Icon(
      icon,
      size: 36,
      color: color,
      shadows: const [Shadow(blurRadius: 6, color: Colors.black45)],
    );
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
