import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../../core/data/fliq_api.dart';
import '../../core/links/deep_links.dart';
import '../../core/networking/api_exception.dart';
import '../../core/networking/api_client.dart';
import '../../core/push/push_messaging.dart';
import '../../core/realtime/live_updates.dart';
import '../create/create_screen.dart';
import '../feed/feed_screen.dart';
import '../feed/video_pager_screen.dart';
import '../inbox/chat_screen.dart';
import '../inbox/inbox_screen.dart';
import '../discover/discover_screen.dart';
import '../feed/format.dart';
import '../profile/profile_screen.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';

/// Signed-in shell, laid out like the website on a phone: Home (the feed),
/// Discover, a "+" button to post, Inbox and Profile along the bottom. Also keeps live updates (badges, new messages)
/// running while signed in.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) => ChangeNotifierProvider<LiveUpdates>(
    create: (c) => LiveUpdates(
      api: c.read<FliqApi>(),
      client: c.read<ApiClient>(),
      connector:
          c.read<RealtimeConnector?>() ?? const SupabaseRealtimeConnector(),
    )..start(),
    child: const _HomeShell(),
  );
}

class _HomeShell extends StatefulWidget {
  const _HomeShell();

  @override
  State<_HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<_HomeShell> {
  int _tab = 0;

  /// Goes up each time the feed's bell asks the Inbox to show Activity.
  int _activityRequests = 0;
  final _subs = <StreamSubscription<Object>>[];

  @override
  void initState() {
    super.initState();
    _startPush();
    _startLinks();
  }

  /// Opens fliqapp.app links (videos, profiles) shared with this person.
  Future<void> _startLinks() async {
    final links = context.read<DeepLinks?>();
    if (links == null) return;
    _subs.add(links.links.listen(_openLink));
    try {
      final first = await links.initial();
      if (first != null) _openLink(first);
    } catch (e) {
      debugPrint('[links] $e');
    }
  }

  Future<void> _openLink(Uri uri) async {
    final target = parseFliqLink(uri);
    if (target == null || !mounted) return;
    final nav = Navigator.of(context);
    switch (target) {
      case ProfileLink(:final username):
        nav.push(
          MaterialPageRoute(builder: (_) => ProfileScreen(username: username)),
        );
      case VideoLink(:final videoId):
        final messenger = ScaffoldMessenger.of(context);
        try {
          final video = await context.read<FliqApi>().video(videoId);
          if (mounted) await openVideoPager(context, [video], 0);
        } on ApiException catch (e) {
          messenger.showSnackBar(SnackBar(content: Text(e.message)));
        }
    }
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  /// Registers this phone for push notifications and opens what's tapped.
  Future<void> _startPush() async {
    final push = context.read<PushMessaging?>();
    if (push == null) return;
    final api = context.read<FliqApi>();
    final auth = context.read<AuthState>();
    _subs.add(push.taps.listen(_openTap));
    try {
      var token = await push.start();
      if (token == null || !mounted) return;
      await api.registerPushToken(token, push.platform);
      auth.beforeLogout = () => api.removePushToken(token!);
      _subs.add(
        push.tokenRefresh.listen((fresh) {
          token = fresh;
          api.registerPushToken(fresh, push.platform).catchError((_) {});
        }),
      );
    } catch (e) {
      debugPrint('[push] not available: $e');
    }
  }

  void _openTap(PushTap tap) {
    if (!mounted) return;
    final conversationId = tap.conversationId;
    if (conversationId != null) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            conversationId: conversationId,
            title: tap.title ?? 'Chat',
          ),
        ),
      );
    } else {
      setState(() => _tab = 2); // Inbox
    }
  }

  Future<void> _openCreate() async {
    final status = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const CreateScreen(),
      ),
    );
    if (!mounted || status == null) return;
    final message = switch (status) {
      'published' => 'Posted to FLIQ!',
      'processing' => 'Still processing. Your post will appear on your profile in a few minutes.',
      'draft' => 'Saved to your drafts.',
      _ => 'Saved.',
    };
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final me = context.select<AuthState, FliqUserLite?>(
      (a) => a.user == null
          ? null
          : FliqUserLite(
              a.user!.username,
              a.user!.displayName,
              a.user!.avatarUrl,
            ),
    );
    final username = me?.username;
    final unread = context.select<LiveUpdates, int>((l) => l.counts.messages);
    final notifications = context.select<LiveUpdates, int>(
      (l) => l.counts.notifications,
    );
    return Scaffold(
      backgroundColor: Colors.black,
      body: IndexedStack(
        index: _tab,
        sizing: StackFit.expand,
        children: [
          FeedScreen(
            isVisible: _tab == 0,
            notifications: notifications,
            onBell: () => setState(() {
              _activityRequests++;
              _tab = 2;
            }),
          ),
          DiscoverScreen(isVisible: _tab == 1),
          InboxScreen(
            isVisible: _tab == 2,
            activityRequests: _activityRequests,
          ),
          if (username != null)
            ProfileScreen(
              key: ValueKey(username),
              username: username,
              showBack: false,
            )
          else
            const SizedBox(),
        ],
      ),
      bottomNavigationBar: _BottomBar(
        me: me,
        selected: _tab,
        unread: unread,
        onTab: (t) => setState(() => _tab = t),
        onCreate: _openCreate,
      ),
    );
  }
}

/// Just what the bottom bar needs about the signed-in person.
class FliqUserLite {
  const FliqUserLite(this.username, this.displayName, this.avatarUrl);
  final String username;
  final String displayName;
  final String? avatarUrl;

  @override
  bool operator ==(Object other) =>
      other is FliqUserLite &&
      other.username == username &&
      other.displayName == displayName &&
      other.avatarUrl == avatarUrl;

  @override
  int get hashCode => Object.hash(username, displayName, avatarUrl);
}

/// The website's phone bottom bar: Home, Discover, the gradient "+",
/// Inbox, and your picture for Profile.
class _BottomBar extends StatelessWidget {
  const _BottomBar({
    required this.me,
    required this.selected,
    required this.unread,
    required this.onTab,
    required this.onCreate,
  });

  final FliqUserLite? me;
  final int selected;
  final int unread;
  final ValueChanged<int> onTab;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Color(0xF20B0B12),
        border: Border(top: BorderSide(color: FliqColors.borderStrong)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Row(
            children: [
              _NavItem(
                label: 'Home',
                icon: Icons.home_outlined,
                active: selected == 0,
                onTap: () => onTab(0),
              ),
              _NavItem(
                key: const Key('discover_tab'),
                label: 'Discover',
                icon: Icons.explore_outlined,
                active: selected == 1,
                onTap: () => onTab(1),
              ),
              Expanded(
                child: Center(
                  child: PressScale(
                    key: const Key('create_button'),
                    onTap: onCreate,
                    child: Semantics(
                      button: true,
                      label: 'Create',
                      child: Container(
                        width: 56,
                        height: 44,
                        decoration: BoxDecoration(
                          gradient: FliqColors.brandGradient,
                          borderRadius: BorderRadius.circular(16),
                          boxShadow: [
                            BoxShadow(
                              color: FliqColors.magenta.withValues(alpha: 0.6),
                              blurRadius: 20,
                              spreadRadius: -2,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.add_rounded,
                          color: Colors.white,
                          size: 30,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              _NavItem(
                key: const Key('inbox_tab'),
                label: 'Inbox',
                icon: Icons.chat_bubble_outline_rounded,
                active: selected == 2,
                badge: unread,
                onTap: () => onTab(2),
              ),
              _NavItem(
                key: const Key('profile_tab'),
                label: 'Profile',
                icon: Icons.person_outline_rounded,
                active: selected == 3,
                avatar: me == null
                    ? null
                    : Avatar(
                        url: me!.avatarUrl,
                        name: me!.displayName,
                        size: 26,
                      ),
                onTap: () => onTab(3),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    super.key,
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
    this.badge = 0,
    this.avatar,
  });

  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onTap;
  final int badge;
  final Widget? avatar;

  @override
  Widget build(BuildContext context) {
    Widget glyph;
    if (avatar != null) {
      // Your picture: grey when another tab is open, ringed when this one is.
      glyph = active
          ? Container(
              padding: const EdgeInsets.all(1.5),
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: FliqColors.brandDiagonal,
              ),
              child: avatar,
            )
          : Opacity(
              opacity: 0.7,
              child: ColorFiltered(
                colorFilter: const ColorFilter.matrix([
                  0.2126, 0.7152, 0.0722, 0, 0, //
                  0.2126, 0.7152, 0.0722, 0, 0, //
                  0.2126, 0.7152, 0.0722, 0, 0, //
                  0, 0, 0, 1, 0,
                ]),
                child: avatar,
              ),
            );
    } else {
      glyph = active
          ? GradientText.icon(icon, size: 26)
          : Icon(icon, color: const Color(0xFF8B8B96), size: 26);
    }
    if (badge > 0) {
      glyph = Badge(
        backgroundColor: FliqColors.danger,
        offset: const Offset(6, -6),
        label: Text(badge > 99 ? '99+' : '$badge'),
        child: glyph,
      );
    }
    return Expanded(
      child: Semantics(
        button: true,
        selected: active,
        label: label,
        excludeSemantics: true,
        child: InkResponse(
          onTap: onTap,
          radius: 32,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(height: 28, child: Center(child: glyph)),
              const SizedBox(height: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w500,
                  color: active ? Colors.white : FliqColors.muted2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
