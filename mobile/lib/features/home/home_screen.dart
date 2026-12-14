import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../../core/data/fliq_api.dart';
import '../../core/networking/api_client.dart';
import '../../core/push/push_messaging.dart';
import '../../core/realtime/live_updates.dart';
import '../create/create_screen.dart';
import '../feed/feed_screen.dart';
import '../inbox/chat_screen.dart';
import '../inbox/inbox_screen.dart';
import '../live/live_list_screen.dart';
import '../profile/profile_screen.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';

/// Signed-in shell: Home (the feed), a "+" button to post, LIVE, Inbox and
/// Profile along the bottom. Also keeps live updates (badges, new messages)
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
  final _subs = <StreamSubscription<Object>>[];

  @override
  void initState() {
    super.initState();
    _startPush();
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
      _ => 'Saved.',
    };
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final username = context.select<AuthState, String?>(
      (a) => a.user?.username,
    );
    final unread = context.select<LiveUpdates, int>((l) => l.counts.total);
    return Scaffold(
      backgroundColor: Colors.black,
      body: IndexedStack(
        index: _tab,
        sizing: StackFit.expand,
        children: [
          FeedScreen(isVisible: _tab == 0),
          LiveListScreen(isVisible: _tab == 1),
          InboxScreen(isVisible: _tab == 2),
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
        // On the feed the bar sits on black like TikTok; elsewhere on the surface colour.
        overVideo: _tab == 0,
        selected: _tab,
        unread: unread,
        onTab: (t) => setState(() => _tab = t),
        onCreate: _openCreate,
      ),
    );
  }
}

/// TikTok-style bottom bar: four tabs and a gradient "+" in the middle.
class _BottomBar extends StatelessWidget {
  const _BottomBar({
    required this.overVideo,
    required this.selected,
    required this.unread,
    required this.onTab,
    required this.onCreate,
  });

  final bool overVideo;
  final int selected;
  final int unread;
  final ValueChanged<int> onTab;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: overVideo ? Colors.black : FliqColors.surface,
        border: const Border(
          top: BorderSide(color: FliqColors.border, width: 0.5),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 58,
          child: Row(
            children: [
              _NavItem(
                label: 'Home',
                icon: Icons.home_outlined,
                activeIcon: Icons.home_rounded,
                active: selected == 0,
                onTap: () => onTab(0),
              ),
              _NavItem(
                key: const Key('live_tab'),
                label: 'LIVE',
                icon: Icons.live_tv_outlined,
                activeIcon: Icons.live_tv_rounded,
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
                      label: 'Post',
                      child: Container(
                        width: 50,
                        height: 34,
                        decoration: BoxDecoration(
                          gradient: FliqColors.brandGradient,
                          borderRadius: BorderRadius.circular(11),
                          boxShadow: [
                            BoxShadow(
                              color: FliqColors.magenta.withValues(alpha: 0.45),
                              blurRadius: 12,
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.add_rounded,
                          color: Colors.white,
                          size: 28,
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
                activeIcon: Icons.chat_bubble_rounded,
                active: selected == 2,
                badge: unread,
                onTap: () => onTab(2),
              ),
              _NavItem(
                key: const Key('profile_tab'),
                label: 'Profile',
                icon: Icons.person_outline_rounded,
                activeIcon: Icons.person_rounded,
                active: selected == 3,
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
    required this.activeIcon,
    required this.active,
    required this.onTap,
    this.badge = 0,
  });

  final String label;
  final IconData icon;
  final IconData activeIcon;
  final bool active;
  final VoidCallback onTap;
  final int badge;

  @override
  Widget build(BuildContext context) {
    final color = active ? Colors.white : FliqColors.muted;
    Widget glyph = AnimatedSwitcher(
      duration: const Duration(milliseconds: 180),
      transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
      child: Icon(
        active ? activeIcon : icon,
        key: ValueKey(active),
        color: color,
        size: 26,
      ),
    );
    if (badge > 0) {
      glyph = Badge(
        backgroundColor: FliqColors.like,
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
              glyph,
              const SizedBox(height: 2),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
