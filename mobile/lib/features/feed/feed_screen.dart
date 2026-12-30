import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/video.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_icons.dart';
import '../discover/search_screen.dart';
import '../live/live_list_screen.dart';
import 'cinema.dart';
import 'suggested_accounts.dart';
import 'video_page.dart';
import 'video_preloader.dart';

/// The home feed in the Cinema look, with Following / For You / Friends
/// tabs. LIVE is top left (tap it, or swipe it left) and Search top right.
/// Notifications live in Inbox → Activity.
class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key, required this.isVisible});

  /// False while another bottom tab is showing, so the video pauses.
  final bool isVisible;

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  String _tab = 'foryou';
  final _controller = PageController(viewportFraction: cinemaFraction);
  final _refresh = GlobalKey<RefreshIndicatorState>();
  final List<FliqVideo> _videos = [];
  int _index = 0;
  int? _nextOffset = 0;
  bool _loading = false;
  String? _error;

  /// Gets videos ready so swiping feels instant. The next one already stands
  /// at the side and loads itself, so this starts with the one after it.
  final _preloader = VideoPreloader<VideoPlayerController>(
    open: openPlayer,
    close: (p) => p.dispose(),
  );

  void _warmUpcoming() {
    final after = _index + 2;
    _preloader.warm([if (after < _videos.length) _videos[after]]);
  }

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

  void _openSearch() =>
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const SearchScreen()));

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
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(child: _body()),
        // Hidden while "Clear display" is on.
        ValueListenableBuilder<bool>(
          valueListenable: feedClean,
          builder: (context, clean, header) =>
              clean ? const SizedBox.shrink() : header!,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Header: LIVE, Following / For You / Friends, Search.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Builder(
                  builder: (context) => SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 6, 0),
                      child: Row(
                        children: [
                          _LiveHandle(onOpen: _openLive),
                          const SizedBox(width: 12),
                          Expanded(
                            // Shrinks the labels a little on narrow phones.
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _TabLabel(
                                    'Following',
                                    key: const Key('tab_following'),
                                    selected: _tab == 'following',
                                    onTap: () => _switchTab('following'),
                                  ),
                                  const SizedBox(width: 16),
                                  _TabLabel(
                                    'For You',
                                    key: const Key('tab_foryou'),
                                    selected: _tab == 'foryou',
                                    onTap: () => _switchTab('foryou'),
                                  ),
                                  const SizedBox(width: 16),
                                  _TabLabel(
                                    'Friends',
                                    key: const Key('tab_friends'),
                                    selected: _tab == 'friends',
                                    onTap: () => _switchTab('friends'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          IconButton(
                            key: const Key('feed_search'),
                            tooltip: 'Search',
                            onPressed: _openSearch,
                            icon: const FliqIcon(FliqGlyph.search, size: 24),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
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
      key: _refresh,
      color: Colors.black,
      backgroundColor: Colors.white,
      edgeOffset: MediaQuery.paddingOf(context).top + 40,
      onRefresh: () => _load(reset: true),
      child: CinemaPager(
        controller: _controller,
        topInset: 56,
        onRefresh: () => _refresh.currentState?.show(),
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
          preload: widget.isVisible && i == _index + 1,
          passed: i < _index,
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
      child: Padding(
        // A tall touch area so it's easy to hit.
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: AnimatedSlide(
          duration: Duration(milliseconds: _drag == 0 ? 180 : 0),
          offset: Offset(_drag / 160, 0),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white70, width: 1.2),
            ),
            child: const Text(
              'LIVE',
              style: TextStyle(
                fontSize: 12,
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
    return GestureDetector(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : const Color(0xFFA6ACB2),
            fontSize: 17,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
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
