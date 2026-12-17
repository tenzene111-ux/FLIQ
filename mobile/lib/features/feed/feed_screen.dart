import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/video.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_icons.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import 'suggested_accounts.dart';
import 'video_page.dart';
import 'video_preloader.dart';

/// Full-screen vertical feed with "For You" / "Following" tabs, like the website.
class FeedScreen extends StatefulWidget {
  const FeedScreen({
    super.key,
    required this.isVisible,
    this.onBell,
    this.notifications = 0,
  });

  /// Unread notifications, shown on the bell.
  final int notifications;

  /// Opens your notifications (the bell at the top right).
  final VoidCallback? onBell;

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
        // The website's feed header: logo, For You / Following, bell.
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
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _TabLabel(
                            'For You',
                            selected: _tab == 'foryou',
                            onTap: () => _switchTab('foryou'),
                          ),
                          const SizedBox(width: 16),
                          _TabLabel(
                            'Following',
                            selected: _tab == 'following',
                            onTap: () => _switchTab('following'),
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
                    _Bell(onTap: widget.onBell, count: widget.notifications),
                  ],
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
        ),
      ),
    );
  }
}

class _Bell extends StatelessWidget {
  const _Bell({this.onTap, required this.count});
  final VoidCallback? onTap;
  final int count;

  @override
  Widget build(BuildContext context) {
    Widget icon = const FliqIcon(FliqGlyph.bell, size: 25, shadow: true);
    if (count > 0) {
      icon = Badge(
        backgroundColor: FliqColors.danger,
        label: Text(count > 99 ? '99+' : '$count'),
        child: icon,
      );
    }
    return IconButton(
      key: const Key('feed_bell'),
      tooltip: 'Activity',
      onPressed: onTap,
      icon: icon,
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
