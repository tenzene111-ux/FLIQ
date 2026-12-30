import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/video.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/glass.dart';
import '../live/live_list_screen.dart';
import 'suggested_accounts.dart';
import 'video_page.dart';
import 'video_preloader.dart';

/// The home feed: full-screen videos, with Following / For You / Friends on a
/// glass bar at the top and LIVE beside it (tap it, or swipe it left).
/// Search is in the tab bar, notifications in Inbox → Activity.
class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key, required this.isVisible});

  /// False while another bottom tab is showing, so the video pauses.
  final bool isVisible;

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

const _preloadAhead = 2;

class _FeedScreenState extends State<FeedScreen> {
  String _tab = 'foryou';
  final _controller = PageController();
  final List<FliqVideo> _videos = [];
  int _index = 0;
  int? _nextOffset = 0;
  bool _loading = false;
  String? _error;

  /// Gets the next videos ready so swiping feels instant.
  final _preloader = VideoPreloader<VideoPlayerController>(
    open: openPlayer,
    close: (p) => p.dispose(),
  );

  void _warmUpcoming() =>
      _preloader.warm(_videos.skip(_index + 1).take(_preloadAhead).toList());

  @override
  void initState() {
    super.initState();
    _load(reset: true);
  }

  @override
  void dispose() {
    _preloader.clear();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load({bool reset = false}) async {
    if (_loading || (!reset && _nextOffset == null)) return;
    setState(() {
      _loading = true;
      _error = null;
      if (reset) {
        _videos.clear();
        _nextOffset = 0;
        _index = 0;
      }
    });
    try {
      final page = await context.read<FliqApi>().feed(
        _tab,
        offset: _nextOffset ?? 0,
        exclude: _videos.map((v) => v.id).toList(),
      );
      final seen = _videos.map((v) => v.id).toSet();
      final fresh = page.videos.where((v) => !seen.contains(v.id)).toList();
      setState(() {
        _videos.addAll(fresh);
        _nextOffset = fresh.isEmpty ? null : page.nextOffset;
      });
      _warmUpcoming();
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Auto scroll: on to the next video. False at the end of the feed.
  bool _next() {
    if (!_controller.hasClients || _index + 1 >= _videos.length) return false;
    _controller.nextPage(
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
    return true;
  }

  /// LIVE slides in from the right, like swiping to it.
  void _openLive() => Navigator.of(context).push(
    PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 280),
      reverseTransitionDuration: const Duration(milliseconds: 240),
      pageBuilder: (_, _, _) => const LiveListScreen(isVisible: true),
      transitionsBuilder: (_, anim, _, child) => SlideTransition(
        position: Tween(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
        child: child,
      ),
    ),
  );

  void _switchTab(String tab) {
    if (tab == _tab) return;
    setState(() => _tab = tab);
    if (_controller.hasClients) _controller.jumpToPage(0);
    _load(reset: true);
  }

  @override
  Widget build(BuildContext context) {
    const tabs = [
      ('following', 'Following'),
      ('foryou', 'For You'),
      ('friends', 'Friends'),
    ];
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(child: _body()),
        // Hidden while "Clear display" is on.
        ValueListenableBuilder<bool>(
          valueListenable: feedClean,
          builder: (context, clean, header) =>
              clean ? const SizedBox.shrink() : header!,
          child: Align(
            alignment: Alignment.topCenter,
            child: SafeArea(
              bottom: false,
              child: Padding(
                // The speaker button stands to the left of this.
                padding: const EdgeInsets.fromLTRB(64, 8, 14, 0),
                child: BackdropGroup(
                  child: Row(
                    children: [
                      Expanded(
                        child: Glass(
                          key: const Key('feed_tabs'),
                          radius: 21,
                          height: 42,
                          padding: const EdgeInsets.all(5),
                          // Shrinks a little on narrow phones.
                          child: FittedBox(
                            child: Row(
                              children: [
                                for (final (id, label) in tabs)
                                  _TabLabel(
                                    label,
                                    key: Key('tab_$id'),
                                    selected: _tab == id,
                                    onTap: () => _switchTab(id),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      _LiveHandle(onOpen: _openLive),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _body() {
    if (_videos.isEmpty) {
      if (_loading)
        return const Center(
          child: CircularProgressIndicator(color: Colors.white),
        );
      return _Empty(
        message:
            _error ??
            switch (_tab) {
              'following' => 'Follow creators to see their videos here.',
              'friends' =>
                'Friends are people you follow who follow you back. '
                    'Their videos show up here.',
              _ => 'No videos yet.',
            },
        onRetry: () => _load(reset: true),
        suggestions: _error == null && _tab != 'foryou',
      );
    }
    return RefreshIndicator(
      color: Colors.black,
      backgroundColor: Colors.white,
      edgeOffset: MediaQuery.paddingOf(context).top + 50,
      onRefresh: () => _load(reset: true),
      child: PageView.builder(
        controller: _controller,
        scrollDirection: Axis.vertical,
        itemCount: _videos.length,
        onPageChanged: (i) {
          setState(() => _index = i);
          _warmUpcoming();
          if (i >= _videos.length - 3) _load(); // fetch the next page early
        },
        itemBuilder: (context, i) => VideoPage(
          key: ValueKey(_videos[i].id),
          video: _videos[i],
          isActive: widget.isVisible && i == _index,
          preload: i == _index + 1,
          muteOnLeft: true,
          preloader: _preloader,
          onFinished: _next,
        ),
      ),
    );
  }
}

/// The LIVE button. A right-to-left swipe (or a tap) opens
/// LIVE; it follows your finger a little while you drag.
class _LiveHandle extends StatefulWidget {
  const _LiveHandle({required this.onOpen});
  final VoidCallback onOpen;

  @override
  State<_LiveHandle> createState() => _LiveHandleState();
}

class _LiveHandleState extends State<_LiveHandle> {
  double _drag = 0;

  void _end(DragEndDetails d) {
    final open = _drag < -36 || (d.primaryVelocity ?? 0) < -250;
    setState(() => _drag = 0);
    if (open) widget.onOpen();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const Key('feed_live'),
      behavior: HitTestBehavior.opaque,
      onTap: widget.onOpen,
      onHorizontalDragUpdate: (d) =>
          setState(() => _drag = (_drag + d.delta.dx).clamp(-80.0, 0.0)),
      onHorizontalDragEnd: _end,
      onHorizontalDragCancel: () => setState(() => _drag = 0),
      child: AnimatedSlide(
        duration: Duration(milliseconds: _drag == 0 ? 180 : 0),
        offset: Offset(_drag / 160, 0),
        child: const Glass(
          radius: 21,
          height: 42,
          padding: EdgeInsets.symmetric(horizontal: 12),
          child: Center(
            widthFactor: 1,
            child: Text(
              'LIVE',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TabLabel extends StatelessWidget {
  const _TabLabel(
    this.label, {
    super.key,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          height: 32,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: selected ? glassChosen : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({
    required this.message,
    required this.onRetry,
    this.suggestions = false,
  });
  final String message;
  final VoidCallback onRetry;

  /// Also shows suggested accounts to follow.
  final bool suggestions;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 16),
            OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
            if (suggestions) ...[
              const SizedBox(height: 28),
              const SuggestedAccounts(),
            ],
          ],
        ),
      ),
    );
  }
}
