import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../agent/profile_agent.dart';
import '../mirror/mirror_screen.dart';
import '../collections/favorite_folders.dart';
import 'qr_screen.dart';

import 'package:share_plus/share_plus.dart';

import '../../core/config/app_config.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/profile.dart';
import '../../core/models/video.dart';
import '../../core/networking/api_exception.dart';
import '../feed/format.dart';
import '../inbox/chat_screen.dart';
import '../feed/video_grid.dart';
import '../feed/video_pager_screen.dart';
import '../creator/creator_screen.dart';
import '../create/post_queue.dart';
import '../create/scheduled_posts_screen.dart';
import '../playlists/playlists.dart';
import '../future/profile_capsules.dart';
import '../portals/profile_portals.dart';
import '../events/profile_events.dart';
import '../opportunity/profile_listings.dart';
import '../proof/profile_proof.dart';
import '../settings/edit_profile_screen.dart';
import '../settings/settings_screen.dart';
import '../../core/ui/fliq_icons.dart';
import '../../core/ui/fliq_widgets.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/glass.dart';
import '../../core/ui/safety.dart';

/// A creator's page: picture, follower stats, follow button and their videos.
/// Shows a sign-out button when it's your own profile.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.username,
    this.showBack = true,
    this.initialTab = 'videos',
  });
  final String username;
  final bool showBack;

  /// videos | reposts | liked | saved | drafts
  final String initialTab;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  FliqProfile? _profile;
  List<FliqVideo> _videos = const [];
  String? _error;
  bool _busy = false;

  /// videos | reposts | liked | saved | drafts, as on the website.
  late String _tab = widget.initialTab;
  bool _tabLoading = false;

  /// Counts reloads, so the playlists reload too.
  int _loads = 0;

  StreamSubscription<PostEvent>? _posts;

  @override
  void initState() {
    super.initState();
    _load();
    // Your own profile (the home tab) picks up a new post once its
    // background upload is done.
    if (!widget.showBack) {
      _posts = context.read<PostQueue?>()?.events.listen((e) {
        if (!e.failed && mounted) _load();
      });
    }
  }

  @override
  void dispose() {
    _posts?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final api = context.read<FliqApi>();
    try {
      final results = await Future.wait([
        api.profile(widget.username),
        api.profileVideos(widget.username, tab: _tab),
      ]);
      if (!mounted) return;
      setState(() {
        _profile = results[0] as FliqProfile;
        _videos = results[1] as List<FliqVideo>;
        _error = null;
        _loads++;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _switchTab(String tab) async {
    if (tab == _tab) return;
    setState(() {
      _tab = tab;
      _tabLoading = true;
    });
    try {
      final videos = await context.read<FliqApi>().profileVideos(
        widget.username,
        tab: tab,
      );
      if (mounted && _tab == tab) setState(() => _videos = videos);
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted && _tab == tab) setState(() => _tabLoading = false);
    }
  }

  Future<void> _editProfile() async {
    final saved = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => const EditProfileScreen()));
    if (saved == true && mounted) await _load();
  }

  Future<void> _shareProfile() async {
    final link = Uri.parse(AppConfig.siteUrl)
        .resolve('/profile/${widget.username}')
        .toString();
    await SharePlus.instance.share(ShareParams(text: link));
  }

  Future<void> _openChat() async {
    final p = _profile;
    if (p == null) return;
    setState(() => _busy = true);
    try {
      final id = await context.read<FliqApi>().conversationWith(
        p.user.username,
      );
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            conversationId: id,
            title: p.user.displayName,
            username: p.user.username,
            avatarUrl: p.user.avatarUrl,
          ),
        ),
      );
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleFollow() async {
    final p = _profile!;
    final follow = p.followStatus == 'none';
    setState(() => _busy = true);
    try {
      final status = await context.read<FliqApi>().setFollowing(
        p.user.username,
        follow,
      );
      setState(() {
        if (p.followStatus == 'accepted' && status != 'accepted')
          p.followers -= 1;
        if (p.followStatus != 'accepted' && status == 'accepted')
          p.followers += 1;
        p.followStatus = status;
      });
    } on ApiException catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Your own profile reloads afterwards: a post may have been deleted,
  /// pinned or moved to a playlist.
  Future<void> _openVideo(int i) async {
    await openVideoPager(context, _videos, i);
    if (mounted && (_profile?.isOwn ?? false)) await _load();
  }

  /// The newest post with a picture; other tabs keep the one chosen first.
  String? _backdropUrl;
  String? get _backdrop {
    if (_backdropUrl != null || _tab != 'videos') return _backdropUrl;
    for (final v in _videos) {
      final url = v.thumbnailUrl ?? v.photos.firstOrNull;
      if (url != null && !url.startsWith('data:')) return _backdropUrl = url;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final p = _profile;
    final own = p?.isOwn ?? false;
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        foregroundColor: Colors.white,
        actionsIconTheme: const IconThemeData(color: Colors.white),
        automaticallyImplyLeading: widget.showBack,
        actions: [
          if (own && p != null)
            IconButton(
              key: const Key('profile_qr'),
              tooltip: 'FLIQ code',
              icon: const Icon(Icons.qr_code_2_rounded, size: 24),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ProfileQrScreen(
                    username: p.user.username,
                    displayName: p.user.displayName,
                    avatarUrl: p.user.avatarUrl,
                  ),
                ),
              ),
            ),
          if (own)
            IconButton(
              key: const Key('creator_tools_button'),
              tooltip: 'Creator tools',
              icon: const Icon(Icons.bar_chart_rounded, size: 24),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const CreatorScreen()),
              ),
            ),
          if (own) const AgentHeaderButton(),
          if (own)
            IconButton(
              key: const Key('settings_button'),
              tooltip: 'Settings',
              icon: const Icon(Icons.settings_outlined, size: 24),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
              ),
            ),
          if (p != null && !own)
            IconButton(
              key: const Key('profile_more'),
              tooltip: 'More',
              icon: const FliqIcon(FliqGlyph.more, size: 24),
              onPressed: () => showUserSafetySheet(
                context,
                userId: p.user.id,
                username: p.user.username,
                onBlocked: () {
                  if (widget.showBack && Navigator.of(context).canPop()) {
                    Navigator.of(context).pop();
                  }
                },
              ),
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          _Backdrop(url: _backdrop, seed: widget.username),
          _error != null
              ? Center(child: Text(_error!))
              : p == null
              ? const _ProfileSkeleton()
              : Padding(
                  // Scrolls away below the buttons at the top, not under them.
                  padding: EdgeInsets.only(
                    top: MediaQuery.paddingOf(context).top + kToolbarHeight,
                  ),
                  child: RefreshIndicator(onRefresh: _load, child: _body(p)),
                ),
        ],
      ),
    );
  }

  /// A glass card with who this is, then the tabs over a grid of posts.
  Widget _body(FliqProfile p) {
    final tabs = <(String, IconData, String)>[
      ('videos', Icons.videocam_outlined, 'Videos'),
      ('reposts', Icons.repeat_rounded, 'Reposts'),
      if (p.isOwn) ...[
        ('liked', Icons.favorite_border, 'Liked'),
        ('saved', Icons.bookmark_border, 'Saved'),
        ('drafts', Icons.edit_note_rounded, 'Drafts'),
      ],
    ];
    final pad = MediaQuery.paddingOf(context);
    final white = FilledButton.styleFrom(
      backgroundColor: Colors.white,
      foregroundColor: Colors.black,
      minimumSize: const Size(0, 42),
      padding: const EdgeInsets.symmetric(horizontal: 18),
      shape: const StadiumBorder(),
      textStyle: const TextStyle(
        fontFamily: FliqTheme.fontFamily,
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
    );
    final clear = white.copyWith(
      backgroundColor: const WidgetStatePropertyAll(glassChosen),
      foregroundColor: const WidgetStatePropertyAll(Colors.white),
    );
    final shareButton = GlassButton(
      key: const Key('share_profile_button'),
      label: 'Share profile',
      blur: false,
      size: 40,
      onTap: _shareProfile,
      child: const FliqIcon(FliqGlyph.share, size: 19),
    );
    // FLIQ MIRROR: the way into this creator's 3D space.
    final mirrorButton = GlassButton(
      key: const Key('profile_mirror'),
      label: p.isOwn ? 'My 3D space' : 'Enter 3D space',
      blur: false,
      size: 40,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MirrorScreen(username: p.user.username),
        ),
      ),
      child: const Icon(
        Icons.view_in_ar_rounded,
        size: 20,
        color: Colors.white,
      ),
    );
    final card = Glass(
      // What's behind is blurred already.
      blur: false,
      radius: 34,
      padding: const EdgeInsets.fromLTRB(22, 22, 16, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Avatar(url: p.user.avatarUrl, name: p.user.displayName, size: 84),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            p.user.displayName,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 25,
                              height: 1.15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (p.user.isVerified)
                          const Padding(
                            padding: EdgeInsets.only(left: 6),
                            child: Icon(
                              Icons.verified,
                              size: 20,
                              color: Colors.white,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '@${p.user.username}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        color: Color(0xE0FFFFFF),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                children: [
                  mirrorButton,
                  const SizedBox(height: 6),
                  shareButton,
                ],
              ),
            ],
          ),
          if (p.user.bio?.isNotEmpty ?? false)
            Padding(
              padding: const EdgeInsets.only(top: 16, right: 6),
              child: Text(
                p.user.bio!,
                style: const TextStyle(fontSize: 15, height: 1.35),
              ),
            ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                // Shrinks a little on narrow phones.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    children: [
                      _Stat(value: p.following, label: 'Following'),
                      _Stat(value: p.followers, label: 'Followers'),
                      _Stat(value: p.likes, label: 'Likes'),
                    ],
                  ),
                ),
              ),
              if (p.isOwn)
                FilledButton(
                  key: const Key('edit_profile_button'),
                  style: white,
                  onPressed: _editProfile,
                  child: const Text('Edit', semanticsLabel: 'Edit profile'),
                ),
            ],
          ),
          if (!p.isOwn)
            Padding(
              padding: const EdgeInsets.only(top: 18, right: 6),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      key: const Key('follow_button'),
                      style: p.followStatus == 'none' ? white : clear,
                      onPressed: _busy ? null : _toggleFollow,
                      child: Text(switch (p.followStatus) {
                        'none' => 'Follow',
                        'pending' => 'Requested',
                        _ => 'Following',
                      }),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      key: const Key('message_button'),
                      style: clear,
                      onPressed: _busy ? null : _openChat,
                      child: const Text('Message'),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(14, 4, 14, 14),
            child: Column(
              children: [
                card,
                ProfileAgentButton(
                  key: ValueKey('agent_${p.user.username}'),
                  username: p.user.username,
                  isMe: p.isOwn,
                ),
                ProfileCapsulesChip(username: p.user.username),
                ProfileProofChip(username: p.user.username, isMe: p.isOwn),
                ProfilePortals(
                  key: ValueKey('portals_${p.user.username}'),
                  username: p.user.username,
                ),
                ProfileEvents(
                  key: ValueKey('events_${p.user.username}'),
                  username: p.user.username,
                ),
                ProfileListings(
                  key: ValueKey('listings_${p.user.username}'),
                  username: p.user.username,
                ),
              ],
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: Glass(
              blur: false,
              radius: 23,
              height: 46,
              padding: const EdgeInsets.all(5),
              child: Row(
                children: [
                  for (final (id, _, label) in tabs)
                    Expanded(
                      // Longer names get more room.
                      flex: 24 + label.length * 5,
                      child: Semantics(
                        button: true,
                        selected: _tab == id,
                        child: InkWell(
                          key: Key('profile_tab_$id'),
                          borderRadius: BorderRadius.circular(18),
                          onTap: () => _switchTab(id),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            alignment: Alignment.center,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            decoration: BoxDecoration(
                              color: _tab == id
                                  ? glassChosen
                                  : Colors.white.withValues(alpha: 0),
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                label,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: _tab == id
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (_tab == 'videos')
          SliverToBoxAdapter(
            child: ProfilePlaylists(
              username: p.user.username,
              isOwn: p.isOwn,
              version: _loads,
            ),
          ),
        if (_tab == 'drafts')
          SliverToBoxAdapter(
            child: ListTile(
              key: const Key('open_scheduled'),
              leading: const Icon(Icons.schedule_rounded),
              title: const Text('Scheduled posts'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ScheduledPostsScreen(),
                ),
              ),
            ),
          ),
        if (_tab == 'saved')
          SliverToBoxAdapter(
            child: ListTile(
              key: const Key('open_folders'),
              leading: const Icon(Icons.folder_outlined),
              title: const Text('Favorites folders'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const FavoriteFoldersScreen(),
                ),
              ),
            ),
          ),
        if (_tabLoading)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_videos.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyState(
              icon: tabs.firstWhere((t) => t.$1 == _tab).$2,
              title: switch (_tab) {
                'reposts' => 'No reposts yet',
                'liked' => 'No liked videos yet',
                'saved' => 'Nothing saved yet',
                'drafts' => 'No drafts',
                _ => 'No videos yet',
              },
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            sliver: SliverVideoGrid(
              videos: _videos,
              onOpen: _openVideo,
              showPinned: _tab == 'videos',
              glass: true,
            ),
          ),
        // The tab bar floats over the end of the page.
        SliverToBoxAdapter(child: SizedBox(height: pad.bottom + 14)),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});
  final int value;
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          formatCount(value),
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
        Text(
          label,
          style: const TextStyle(fontSize: 13, color: Color(0xE0FFFFFF)),
        ),
      ],
    ),
  );
}

/// Behind the page: this person's own post, large and blurred, or their
/// colours until they have one.
class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.url, required this.seed});
  final String? url;
  final String seed;

  @override
  Widget build(BuildContext context) {
    final colors = paletteFor(seed);
    final plain = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(colors[0], Colors.black, 0.45)!,
            Color.lerp(colors[1], Colors.black, 0.75)!,
          ],
        ),
      ),
    );
    // Drawn once and kept, however much the page above it scrolls.
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          plain,
          if (url != null)
            ImageFiltered(
              imageFilter: glassBackdrop,
              child: Image.network(
                url!,
                fit: BoxFit.cover,
                cacheWidth: 240, // it's blurred: a small copy is enough
                errorBuilder: (_, _, _) => const SizedBox(),
              ),
            ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x1A000000), Color(0x80000000)],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileSkeleton extends StatelessWidget {
  const _ProfileSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.only(top: 120),
      children: [
        const Center(child: Skeleton(height: 96, circle: true)),
        const SizedBox(height: 14),
        const Center(child: Skeleton(width: 140, height: 18)),
        const SizedBox(height: 18),
        const Center(child: Skeleton(width: 220, height: 36)),
        const SizedBox(height: 24),
        GridView.count(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisCount: 3,
          mainAxisSpacing: 2,
          crossAxisSpacing: 2,
          childAspectRatio: 0.75,
          children: List.generate(9, (_) => const Skeleton(radius: 0)),
        ),
      ],
    );
  }
}
