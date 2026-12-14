import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/profile.dart';
import '../../core/models/video.dart';
import '../../core/networking/api_exception.dart';
import '../feed/format.dart';
import '../inbox/chat_screen.dart';
import '../feed/video_page.dart';
import '../creator/creator_screen.dart';
import '../settings/settings_screen.dart';
import '../../core/ui/fliq_widgets.dart';
import '../../core/ui/fliq_theme.dart';

/// A creator's page: picture, follower stats, follow button and their videos.
/// Shows a sign-out button when it's your own profile.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.username,
    this.showBack = true,
  });
  final String username;
  final bool showBack;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  FliqProfile? _profile;
  List<FliqVideo> _videos = const [];
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<FliqApi>();
    try {
      final results = await Future.wait([
        api.profile(widget.username),
        api.profileVideos(widget.username),
      ]);
      if (!mounted) return;
      setState(() {
        _profile = results[0] as FliqProfile;
        _videos = results[1] as List<FliqVideo>;
        _error = null;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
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

  void _openVideo(int i) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          extendBodyBehindAppBar: true,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            foregroundColor: Colors.white,
          ),
          body: _ProfileVideoPager(videos: _videos, initial: i),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = _profile;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: widget.showBack,
        title: Text(p?.user.displayName ?? '@${widget.username}'),
        centerTitle: true,
        actions: [
          if (p?.isOwn ?? false)
            IconButton(
              key: const Key('creator_tools_button'),
              tooltip: 'Creator tools',
              icon: const Icon(Icons.insights),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const CreatorScreen()),
              ),
            ),
          if (p?.isOwn ?? false)
            IconButton(
              key: const Key('settings_button'),
              tooltip: 'Settings',
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
              ),
            ),
          if (p?.isOwn ?? false)
            IconButton(
              key: const Key('logout_button'),
              tooltip: 'Sign out',
              icon: const Icon(Icons.logout),
              onPressed: () => context.read<AuthState>().logout(),
            ),
        ],
      ),
      body: _error != null
          ? Center(child: Text(_error!))
          : p == null
          ? const _ProfileSkeleton()
          : RefreshIndicator(onRefresh: _load, child: _body(p)),
    );
  }

  Widget _body(FliqProfile p) {
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Column(
              children: [
                Avatar(
                  url: p.user.avatarUrl,
                  name: p.user.displayName,
                  size: 92,
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      '@${p.user.username}',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (p.user.isVerified)
                      const Padding(
                        padding: EdgeInsets.only(left: 4),
                        child: Icon(
                          Icons.verified,
                          size: 16,
                          color: Color(0xFF20D5EC),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _Stat(value: p.following, label: 'Following'),
                    _Stat(value: p.followers, label: 'Followers'),
                    _Stat(value: p.likes, label: 'Likes'),
                  ],
                ),
                const SizedBox(height: 16),
                if (!p.isOwn)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 150,
                        child: p.followStatus == 'none'
                            ? FilledButton(
                                key: const Key('follow_button'),
                                style: FilledButton.styleFrom(
                                  backgroundColor: FliqColors.magenta,
                                ),
                                onPressed: _busy ? null : _toggleFollow,
                                child: const Text('Follow'),
                              )
                            : OutlinedButton(
                                key: const Key('follow_button'),
                                onPressed: _busy ? null : _toggleFollow,
                                child: Text(
                                  p.followStatus == 'pending'
                                      ? 'Requested'
                                      : 'Following',
                                ),
                              ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 120,
                        child: OutlinedButton(
                          key: const Key('message_button'),
                          onPressed: _busy ? null : _openChat,
                          child: const Text('Message'),
                        ),
                      ),
                    ],
                  ),
                if (p.user.bio?.isNotEmpty ?? false)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(32, 14, 32, 0),
                    child: Text(p.user.bio!, textAlign: TextAlign.center),
                  ),
              ],
            ),
          ),
        ),
        if (_videos.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyState(
              icon: Icons.video_library_outlined,
              title: 'No videos yet',
            ),
          )
        else
          SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              childAspectRatio: 3 / 4,
              crossAxisSpacing: 1.5,
              mainAxisSpacing: 1.5,
            ),
            itemCount: _videos.length,
            itemBuilder: (_, i) {
              final v = _videos[i];
              final thumb =
                  v.thumbnailUrl ?? (v.photos.isEmpty ? null : v.photos.first);
              return GestureDetector(
                onTap: () => _openVideo(i),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(
                      color: Colors.black26,
                      child: thumb == null
                          ? null
                          : Image.network(
                              thumb,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => const SizedBox(),
                            ),
                    ),
                    Positioned(
                      left: 6,
                      bottom: 4,
                      child: Row(
                        children: [
                          const Icon(
                            Icons.play_arrow_outlined,
                            size: 16,
                            color: Colors.white,
                          ),
                          Text(
                            formatCount(v.views),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              shadows: [Shadow(blurRadius: 3)],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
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
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Column(
      children: [
        Text(
          formatCount(value),
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        Text(
          label,
          style: const TextStyle(fontSize: 13, color: Colors.white60),
        ),
      ],
    ),
  );
}

/// Swipe through a profile's videos starting at the one tapped.
class _ProfileVideoPager extends StatefulWidget {
  const _ProfileVideoPager({required this.videos, required this.initial});
  final List<FliqVideo> videos;
  final int initial;

  @override
  State<_ProfileVideoPager> createState() => _ProfileVideoPagerState();
}

class _ProfileVideoPagerState extends State<_ProfileVideoPager> {
  late final _controller = PageController(initialPage: widget.initial);
  late int _index = widget.initial;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PageView.builder(
    controller: _controller,
    scrollDirection: Axis.vertical,
    itemCount: widget.videos.length,
    onPageChanged: (i) => setState(() => _index = i),
    itemBuilder: (_, i) => VideoPage(
      video: widget.videos[i],
      isActive: i == _index,
      preload: i == _index + 1,
    ),
  );
}

class _ProfileSkeleton extends StatelessWidget {
  const _ProfileSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.only(top: 24),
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
