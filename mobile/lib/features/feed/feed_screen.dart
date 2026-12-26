import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/video.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_icons.dart';
import '../../core/ui/fliq_widgets.dart';
import '../discover/search_screen.dart';
import '../live/live_list_screen.dart';
import 'suggested_accounts.dart';
import 'video_page.dart';
import 'video_preloader.dart';

/// Full-screen vertical feed with Following / For You / Friends tabs.
/// Top right: Search, and below it a LIVE button you can tap or swipe left.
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
  final _controller = PageController();
  final List<FliqVideo> _videos = [];
  int _index = 0;
  int? _nextOffset = 0;
  bool _loading = false;
  String? _error;

  /// Gets the next two videos ready so swiping feels instant.
  final _preloader = VideoPreloader<VideoPlayerController>(
    open: openPlayer,
    close: (p) => p.dispose(),
  );
  static const _preloadAhead = 2;

  void _warmUpcoming() {
    final from = _index + 1;
    if (from >= _videos.length) return _preloader.warm(const []);
    final to = (from + _preloadAhead).clamp(0, _videos.length);
    _preloader.warm(_videos.sublist(from, to));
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
              // Header: logo, Following / For You / Friends, Search; LIVE below.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x99000000), Colors.transparent],
                    ),
                  ),
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 12, 12),
                      child: Row(
                        children: [
                          const FliqLogo(size: 24, showName: false),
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
                            icon: const FliqIcon(
                              FliqGlyph.search,
                              size: 24,
                              shadow: true,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // LIVE, just below Search: tap it or swipe it right-to-left.
              Positioned(
                right: 0,
                top: MediaQuery.paddingOf(context).top + 58,
                child: _LiveHandle(onOpen: _openLive),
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
          preloader: _preloader,
          onFinished: _next,
        ),
      ),
    );
  }
}

/// The LIVE button under Search. A right-to-left swipe (or a tap) opens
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
        // A wide touch area so the swipe is easy to start.
        padding: const EdgeInsets.fromLTRB(28, 6, 10, 6),
        child: AnimatedSlide(
          duration: Duration(milliseconds: _drag == 0 ? 180 : 0),
          offset: Offset(_drag / 70, 0),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              gradient: fliqGlassGradient,
              borderRadius: BorderRadius.circular(20),
              boxShadow: const [
                BoxShadow(blurRadius: 10, color: Color(0x66000000)),
              ],
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.chevron_left_rounded, size: 16, color: Colors.white),
                SizedBox(width: 2),
                Text(
                  'LIVE',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                    color: Colors.white,
                  ),
                ),
              ],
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
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              color: selected ? Colors.white : Colors.white60,
              fontSize: 17,
              fontWeight: FontWeight.w600,
              shadows: const [Shadow(blurRadius: 4, color: Colors.black54)],
            ),
          ),
          const SizedBox(height: 4),
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            height: 2.5,
            width: selected ? 18 : 0,
            decoration: BoxDecoration(
              gradient: fliqGlassGradient,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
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
