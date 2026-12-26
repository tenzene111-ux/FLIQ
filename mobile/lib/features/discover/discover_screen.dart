import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/discover.dart';
import '../../core/models/live.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_icons.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/format.dart';
import '../live/live_list_screen.dart';
import '../live/live_room_screen.dart';
import '../profile/profile_screen.dart';
import 'search_screen.dart';
import 'video_list_screen.dart';

/// The Discover tab, laid out like the website's: search, the Live button,
/// the challenge banner, who's LIVE, trending hashtags, top creators and
/// categories.
class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({super.key, required this.isVisible});

  /// Loads the first time the tab is opened, then refreshes on each return.
  final bool isVisible;

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen> {
  DiscoverData? _data;
  List<LiveRoom> _live = const [];
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.isVisible) _load();
  }

  @override
  void didUpdateWidget(DiscoverScreen old) {
    super.didUpdateWidget(old);
    if (widget.isVisible && !old.isVisible) _load();
  }

  Future<void> _load() async {
    final api = context.read<FliqApi>();
    api
        .liveRooms()
        .then((rooms) {
          if (mounted) setState(() => _live = rooms);
        })
        .catchError((Object _) {});
    try {
      final data = await api.discover();
      if (mounted) {
        setState(() {
          _data = data;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  void _openHashtag(String tag) => _push(
    VideoListScreen(title: '#$tag', load: (api) => api.hashtagVideos(tag)),
  );

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return Scaffold(
      backgroundColor: FliqColors.background,
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _load,
          child: CustomScrollView(
            key: const Key('discover_list'),
            slivers: [
              SliverToBoxAdapter(child: _header()),
              if (_error != null && data == null)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: EmptyState(
                    icon: Icons.wifi_off_rounded,
                    title: "Couldn't load Discover",
                    message: _error,
                    actionLabel: 'Try again',
                    onAction: _load,
                  ),
                )
              else if (data == null)
                const SliverToBoxAdapter(child: _DiscoverSkeleton())
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  sliver: SliverList.list(
                    children: [
                      _ChallengeCard(
                        onTap: () => _openHashtag(
                          data.hashtags.isEmpty
                              ? 'fliqstar'
                              : data.hashtags.first.tag,
                        ),
                      ),
                      if (_live.isNotEmpty) ...[
                        const SizedBox(height: 32),
                        _Section(
                          title: 'LIVE Now',
                          onViewAll: () =>
                              _push(const LiveListScreen(isVisible: true)),
                          child: _LiveRow(
                            rooms: _live,
                            onOpen: (r) =>
                                _push(LiveRoomScreen(room: r, isHost: false)),
                          ),
                        ),
                      ],
                      if (data.hashtags.isNotEmpty) ...[
                        const SizedBox(height: 32),
                        _Section(
                          title: 'Trending Hashtags',
                          child: _HashtagList(
                            hashtags: data.hashtags,
                            onOpen: _openHashtag,
                          ),
                        ),
                      ],
                      if (data.creators.isNotEmpty) ...[
                        const SizedBox(height: 32),
                        _Section(
                          title: 'Top Creators',
                          child: _CreatorRow(
                            creators: data.creators,
                            onOpen: (u) => _push(ProfileScreen(username: u)),
                          ),
                        ),
                      ],
                      if (data.categories.isNotEmpty) ...[
                        const SizedBox(height: 32),
                        _Section(
                          title: 'Categories',
                          child: _CategoryGrid(
                            categories: data.categories,
                            onOpen: (c) => _push(
                              VideoListScreen(
                                title: c.label,
                                load: (api) => api.categoryVideos(c.slug),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Discover',
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: GestureDetector(
                key: const Key('discover_search'),
                onTap: () => _push(const SearchScreen()),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 13,
                  ),
                  decoration: BoxDecoration(
                    color: FliqColors.surface2,
                    border: Border.all(color: FliqColors.border),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Row(
                    children: [
                      FliqIcon(
                        FliqGlyph.search,
                        size: 18,
                        color: FliqColors.muted2,
                      ),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Search creators, hashtags or videos',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: FliqColors.muted2,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              key: const Key('live_tab'),
              onTap: () => _push(const LiveListScreen(isVisible: true)),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 13,
                ),
                decoration: BoxDecoration(
                  color: FliqColors.danger.withValues(alpha: 0.15),
                  border: Border.all(
                    color: FliqColors.danger.withValues(alpha: 0.3),
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.sensors, size: 17, color: FliqColors.danger),
                    SizedBox(width: 6),
                    Text(
                      'Live',
                      style: TextStyle(
                        color: FliqColors.danger,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child, this.onViewAll});

  final String title;
  final Widget child;
  final VoidCallback? onViewAll;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
          if (onViewAll != null)
            GestureDetector(
              onTap: onViewAll,
              child: const Row(
                children: [
                  Text(
                    'View all',
                    style: TextStyle(color: FliqColors.muted, fontSize: 12),
                  ),
                  Icon(Icons.chevron_right, size: 16, color: FliqColors.muted),
                ],
              ),
            ),
        ],
      ),
      const SizedBox(height: 12),
      child,
    ],
  );
}

/// The "#FliqStar · Join the challenge" banner.
class _ChallengeCard extends StatelessWidget {
  const _ChallengeCard({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 150),
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: FliqColors.brandDiagonal,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Stack(
        children: [
          const Positioned(
            right: -8,
            top: -8,
            child: Icon(Icons.auto_awesome, size: 64, color: Color(0x4DFFFFFF)),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '#FLIQSTAR',
                style: TextStyle(
                  color: Color(0xCCFFFFFF),
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.6,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Join the challenge',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(FliqSizes.pill),
                ),
                child: const Text(
                  'Join Now',
                  style: TextStyle(
                    color: Colors.black,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _LiveRow extends StatelessWidget {
  const _LiveRow({required this.rooms, required this.onOpen});
  final List<LiveRoom> rooms;
  final ValueChanged<LiveRoom> onOpen;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 160,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: rooms.length > 8 ? 8 : rooms.length,
      separatorBuilder: (_, _) => const SizedBox(width: 16),
      itemBuilder: (_, i) {
        final r = rooms[i];
        return GestureDetector(
          onTap: () => onOpen(r),
          child: SizedBox(
            width: 80,
            child: Column(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.bottomCenter,
                  children: [
                    Avatar(
                      url: r.host.avatarUrl,
                      name: r.host.displayName,
                      size: 76,
                      ring: true,
                    ),
                    Positioned(
                      bottom: -6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: FliqColors.danger,
                          borderRadius: BorderRadius.circular(FliqSizes.pill),
                        ),
                        child: const Text(
                          'LIVE',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  '@${r.host.username}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  '${formatCount(r.viewerCount)} watching',
                  style: const TextStyle(
                    fontSize: 11,
                    color: FliqColors.muted2,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _HashtagList extends StatelessWidget {
  const _HashtagList({required this.hashtags, required this.onOpen});
  final List<TrendingHashtag> hashtags;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      border: Border.all(color: FliqColors.border),
      borderRadius: BorderRadius.circular(16),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (var i = 0; i < hashtags.length; i++) ...[
          if (i > 0) const Divider(height: 1, color: FliqColors.border),
          HashtagTile(
            hashtag: hashtags[i],
            onTap: () => onOpen(hashtags[i].tag),
          ),
        ],
      ],
    ),
  );
}

/// A "#tag · 22M views" row with a few covers on the right.
class HashtagTile extends StatelessWidget {
  const HashtagTile({super.key, required this.hashtag, required this.onTap});
  final TrendingHashtag hashtag;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              gradient: FliqColors.brandSoft,
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            child: const Text(
              '#',
              style: TextStyle(
                color: FliqColors.cyan,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '#${hashtag.tag}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  '${formatCount(hashtag.viewCount)} views',
                  style: const TextStyle(
                    fontSize: 12,
                    color: FliqColors.muted2,
                  ),
                ),
              ],
            ),
          ),
          for (final (i, t) in hashtag.thumbnails.take(3).indexed)
            Transform.translate(
              offset: Offset(-8.0 * i, 0),
              child: Container(
                width: 32,
                height: 40,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: FliqColors.background, width: 2),
                  gradient: LinearGradient(colors: paletteFor('$t$i')),
                ),
                clipBehavior: Clip.antiAlias,
                child: t.startsWith('data:')
                    ? null
                    : Image.network(
                        t,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox(),
                      ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _CreatorRow extends StatelessWidget {
  const _CreatorRow({required this.creators, required this.onOpen});
  final List<CreatorCard> creators;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 156,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: creators.length,
      separatorBuilder: (_, _) => const SizedBox(width: 16),
      itemBuilder: (_, i) {
        final c = creators[i];
        return GestureDetector(
          onTap: () => onOpen(c.user.username),
          child: SizedBox(
            width: 80,
            child: Column(
              children: [
                Avatar(
                  url: c.user.avatarUrl,
                  name: c.user.displayName,
                  size: 80,
                  ring: true,
                  verified: c.user.isVerified,
                ),
                const SizedBox(height: 8),
                Text(
                  c.user.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  formatCount(c.followerCount),
                  style: const TextStyle(
                    fontSize: 11,
                    color: FliqColors.muted2,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _CategoryGrid extends StatelessWidget {
  const _CategoryGrid({required this.categories, required this.onOpen});
  final List<DiscoverCategory> categories;
  final ValueChanged<DiscoverCategory> onOpen;

  static Color _color(String? hex) {
    final v = int.tryParse((hex ?? '').replaceFirst('#', ''), radix: 16);
    return v == null ? FliqColors.purple : Color(0xFF000000 | v);
  }

  @override
  Widget build(BuildContext context) => GridView.count(
    crossAxisCount: 2,
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
    mainAxisSpacing: 12,
    crossAxisSpacing: 12,
    childAspectRatio: 2.9,
    children: [
      for (final c in categories)
        InkWell(
          onTap: () => onOpen(c),
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: FliqColors.surface2,
              border: Border.all(color: FliqColors.border),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: _color(c.color).withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    c.label.characters.first,
                    style: TextStyle(
                      color: _color(c.color),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    c.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
    ],
  );
}

class _DiscoverSkeleton extends StatelessWidget {
  const _DiscoverSkeleton();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      children: [
        const Skeleton(height: 150, radius: 18),
        const SizedBox(height: 32),
        for (var i = 0; i < 4; i++) ...[
          const Skeleton(height: 64, radius: 12),
          const SizedBox(height: 8),
        ],
      ],
    ),
  );
}
