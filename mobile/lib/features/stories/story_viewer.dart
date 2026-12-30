import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/story.dart';
import '../feed/format.dart';

/// Full-screen stories, as on the website: bars along the top, 5 seconds a
/// picture (a video plays to its end), tap right for the next and left for
/// the previous, hold to pause, swipe down to close. Moves on to the next
/// person's stories at the end.
class StoryViewer extends StatefulWidget {
  const StoryViewer({super.key, required this.groups, required this.initial});

  final List<StoryGroup> groups;
  final int initial;

  @override
  State<StoryViewer> createState() => _StoryViewerState();
}

class _StoryViewerState extends State<StoryViewer>
    with SingleTickerProviderStateMixin {
  static const _pictureTime = Duration(seconds: 5);

  late int _group = widget.initial;
  int _story = 0;
  late final AnimationController _timer =
      AnimationController(vsync: this, duration: _pictureTime)
        ..addStatusListener((s) {
          if (s == AnimationStatus.completed) _next();
        });
  VideoPlayerController? _video;
  double _drag = 0;

  StoryGroup get _g => widget.groups[_group];
  FliqStory get _s => _g.stories[_story];

  @override
  void initState() {
    super.initState();
    // Start at the first story this person hasn't seen... the feed only
    // says whether all were seen, so start at the beginning.
    _show();
  }

  @override
  void dispose() {
    _timer.dispose();
    _video?.dispose();
    super.dispose();
  }

  Future<void> _show() async {
    _timer
      ..stop()
      ..reset();
    final old = _video;
    _video = null;
    await old?.dispose();
    final story = _s;
    context.read<FliqApi>().viewStory(story.id).catchError((Object _) {});
    if (_story == _g.stories.length - 1) _g.viewed = true;
    if (story.isVideo) {
      try {
        final v = VideoPlayerController.networkUrl(Uri.parse(story.mediaUrl));
        _video = v;
        await v.initialize();
        if (!mounted || _video != v) return;
        final d = v.value.duration;
        _timer.duration = d > Duration.zero
            ? (d > const Duration(seconds: 60)
                  ? const Duration(seconds: 60)
                  : d)
            : _pictureTime;
        await v.play();
      } catch (_) {
        _timer.duration = _pictureTime;
      }
    } else {
      _timer.duration = _pictureTime;
    }
    if (!mounted) return;
    setState(() {});
    _timer.forward();
  }

  void _next() {
    if (_story < _g.stories.length - 1) {
      setState(() => _story++);
      _show();
    } else if (_group < widget.groups.length - 1) {
      setState(() {
        _group++;
        _story = 0;
      });
      _show();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  void _previous() {
    if (_story > 0) {
      setState(() => _story--);
    } else if (_group > 0) {
      setState(() {
        _group--;
        _story = 0;
      });
    }
    _show();
  }

  void _pause(bool paused) {
    if (paused) {
      _timer.stop();
      _video?.pause();
    } else {
      _timer.forward();
      _video?.play();
    }
  }

  @override
  Widget build(BuildContext context) {
    final story = _s;
    final v = _video;
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        key: const Key('story_viewer'),
        onTapUp: (d) {
          final w = MediaQuery.of(context).size.width;
          if (d.globalPosition.dx < w / 3) {
            _previous();
          } else {
            _next();
          }
        },
        onLongPressStart: (_) => _pause(true),
        onLongPressEnd: (_) => _pause(false),
        onVerticalDragUpdate: (d) =>
            setState(() => _drag = (_drag + d.delta.dy).clamp(0, 400)),
        onVerticalDragEnd: (_) {
          if (_drag > 120) {
            Navigator.of(context).maybePop();
          } else {
            setState(() => _drag = 0);
          }
        },
        child: Transform.translate(
          offset: Offset(0, _drag),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (story.isVideo)
                v != null && v.value.isInitialized
                    ? FittedBox(
                        fit: BoxFit.contain,
                        child: SizedBox(
                          width: v.value.size.width,
                          height: v.value.size.height,
                          child: VideoPlayer(v),
                        ),
                      )
                    : const Center(
                        child: CircularProgressIndicator(color: Colors.white),
                      )
              else
                Image.network(
                  story.mediaUrl,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const Center(
                    child: Icon(
                      Icons.broken_image_outlined,
                      color: Colors.white38,
                      size: 48,
                    ),
                  ),
                ),
              if (story.text != null && story.text!.isNotEmpty)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(
                      story.text!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        shadows: [Shadow(blurRadius: 8, color: Colors.black)],
                      ),
                    ),
                  ),
                ),
              const Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: 140,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.black54, Colors.transparent],
                    ),
                  ),
                ),
              ),
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 6, 0),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          for (var i = 0; i < _g.stories.length; i++)
                            Expanded(
                              child: Container(
                                height: 3,
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white30,
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                alignment: Alignment.centerLeft,
                                child: i < _story
                                    ? Container(color: Colors.white)
                                    : i == _story
                                    ? AnimatedBuilder(
                                        animation: _timer,
                                        builder: (_, _) => FractionallySizedBox(
                                          widthFactor: _timer.value,
                                          child: Container(
                                            decoration: BoxDecoration(
                                              color: Colors.white,
                                              borderRadius:
                                                  BorderRadius.circular(99),
                                            ),
                                          ),
                                        ),
                                      )
                                    : null,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Avatar(
                            url: _g.user.avatarUrl,
                            name: _g.user.displayName,
                            size: 34,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              _g.user.username,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            timeAgo(story.createdAt),
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            key: const Key('story_close'),
                            onPressed: () => Navigator.of(context).maybePop(),
                            icon: const Icon(Icons.close, color: Colors.white),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
