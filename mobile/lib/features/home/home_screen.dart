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
      bottomNavigationBar: NavigationBar(
        height: 60,
        backgroundColor: Colors.black,
        indicatorColor: Colors.transparent,
        // Destination 1 is the "+" button, not a tab.
        selectedIndex: _tab == 0 ? 0 : _tab + 1,
        onDestinationSelected: (i) {
          if (i == 1) {
            _openCreate();
          } else {
            setState(() => _tab = i == 0 ? 0 : i - 1);
          }
        },
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Home',
          ),
          const NavigationDestination(
            key: Key('create_button'),
            icon: Icon(Icons.add_box_outlined, size: 32),
            label: 'Post',
          ),
          const NavigationDestination(
            key: Key('live_tab'),
            icon: Icon(Icons.live_tv_outlined),
            selectedIcon: Icon(Icons.live_tv),
            label: 'LIVE',
          ),
          NavigationDestination(
            key: const Key('inbox_tab'),
            icon: Badge(
              isLabelVisible: unread > 0,
              label: Text(unread > 99 ? '99+' : '$unread'),
              child: const Icon(Icons.chat_bubble_outline),
            ),
            selectedIcon: Badge(
              isLabelVisible: unread > 0,
              label: Text(unread > 99 ? '99+' : '$unread'),
              child: const Icon(Icons.chat_bubble),
            ),
            label: 'Inbox',
          ),
          const NavigationDestination(
            key: Key('profile_tab'),
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: 'Profile',
          ),
        ],
      ),
    );
  }
}
