import '../proof/proof_screen.dart';
import '../cocreate/co_project_screen.dart';
import '../dna/lineage_screen.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../family/family_screen.dart';
import '../settings/screen_time.dart';
import '../../core/auth/auth_state.dart';
import '../../core/data/fliq_api.dart';
import '../../core/links/deep_links.dart';
import '../../core/networking/api_client.dart';
import '../../core/push/push_messaging.dart';
import '../../core/realtime/live_updates.dart';
import '../calls/call_screen.dart';
import '../create/scheduled_posts_screen.dart';
import '../create/create_screen.dart';
import '../create/post_progress_chip.dart';
import '../create/post_queue.dart';
import '../links/open_link.dart';
import '../feed/feed_screen.dart';
import '../future/capsule_screen.dart';
import '../feed/video_page.dart' show feedClean;
import '../inbox/chat_screen.dart';
import '../inbox/inbox_screen.dart';
import '../discover/discover_screen.dart';
import '../profile/profile_screen.dart';
import '../../core/ui/fliq_icons.dart';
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
    _listenForCalls();
    _listenForPosts();
    _screenTime = context.read<ScreenTime>()
      ..onAlert = (alert) {
        if (mounted) showScreenTimeAlert(context, alert);
      };
  }

  ScreenTime? _screenTime;

  @override
  void dispose() {
    if (_screenTime?.onAlert != null) _screenTime!.onAlert = null;
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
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
    if (mounted) await openFliqLink(context, uri);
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

  /// Calls already shown, so a live signal and a push don't ring twice.
  final _shownCalls = <String>{};

  /// Rings this phone when someone calls (while the app is open).
  void _listenForCalls() {
    final live = context.read<LiveUpdates>();
    _subs.add(
      live.signals.listen((s) {
        if (s.event != 'call' || s.payload['status'] != 'ringing') return;
        final myId = context.read<AuthState>().user?.id;
        if (s.payload['callerId'] == myId) return;
        final callId = s.payload['callId'] as String?;
        if (callId != null) _ring(callId);
      }),
    );
  }

  Future<void> _ring(String callId, {String? name}) async {
    if (!_shownCalls.add(callId) || !mounted) return;
    var peerName = name ?? 'Someone';
    String? avatar;
    try {
      final call = await context.read<FliqApi>().call(callId);
      if (!mounted) return;
      final chats = await context.read<FliqApi>().conversations();
      for (final c in chats) {
        if (c.id == call.conversationId) {
          peerName = c.title;
          avatar = c.avatarUrl;
        }
      }
    } catch (_) {}
    if (!mounted) return;
    await showIncomingCall(
      context,
      callId: callId,
      peerName: peerName,
      peerAvatar: avatar,
    );
  }

  void _openTap(PushTap tap) {
    if (!mounted) return;
    final callId = tap.callId;
    if (callId != null) {
      _ring(callId, name: tap.title);
      return;
    }
    final coProjectId = tap.coProjectId;
    if (coProjectId != null) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => CoProjectScreen(projectId: coProjectId),
        ),
      );
      return;
    }
    if (tap.isFamily) {
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const FamilyScreen()));
      return;
    }
    if (tap.isProof) {
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const ProofScreen()));
      return;
    }
    final dnaVideoId = tap.dnaVideoId;
    if (dnaVideoId != null) {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => LineageScreen(videoId: dnaVideoId)),
      );
      return;
    }
    final capsuleId = tap.capsuleId;
    if (capsuleId != null) {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => CapsuleScreen(capsuleId: capsuleId)),
      );
      return;
    }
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

  /// Tells the person when a background post is done, or failed (with
  /// Retry). The chip shows progress until then.
  void _listenForPosts() {
    final queue = context.read<PostQueue>();
    _subs.add(
      queue.events.listen((e) {
        if (!mounted) return;
        final job = e.job;
        final messenger = ScaffoldMessenger.of(context);
        messenger.hideCurrentSnackBar();
        if (e.failed) {
          messenger.showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 8),
              content: Text(
                job.error ?? "Couldn't post. Check your connection.",
              ),
              action: SnackBarAction(
                label: 'Retry',
                onPressed: () => queue.retry(job),
              ),
            ),
          );
          return;
        }
        messenger.showSnackBar(
          SnackBar(
            content: Text(_postedMessage(job.status ?? 'published')),
            action: job.status == 'draft' || job.status == 'processing'
                ? null
                : SnackBarAction(
                    label: 'View',
                    onPressed: () {
                      if (!mounted) return;
                      if (job.status == 'scheduled') {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const ScheduledPostsScreen(),
                          ),
                        );
                      } else {
                        setState(() => _tab = 3);
                      }
                    },
                  ),
          ),
        );
      }),
    );
  }

  static String _postedMessage(String status) => switch (status) {
    'published' => 'Posted to FLIQ!',
    'scheduled' => 'Scheduled. It goes out by itself at the time you picked.',
    'processing' => 'Still processing. Your post will appear on your profile in a few minutes.',
    'draft' => 'Saved to your drafts.',
    _ => 'Saved.',
  };

  Future<void> _openCreate() async {
    final status = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const CreateScreen(),
      ),
    );
    // Queued posts report back through the chip and _listenForPosts.
    if (!mounted || status == null || status == kPostQueued) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(_postedMessage(status))));
  }

  @override
  Widget build(BuildContext context) {
    final username = context.select<AuthState, String?>(
      (a) => a.user?.username,
    );
    final unread = context.select<LiveUpdates, int>((l) => l.counts.messages);
    final notifications = context.select<LiveUpdates, int>(
      (l) => l.counts.notifications,
    );
    return Scaffold(
      backgroundColor: FliqColors.background,
      extendBody: _tab == 0,
      body: Stack(
        fit: StackFit.expand,
        children: [
          IndexedStack(
            index: _tab,
            sizing: StackFit.expand,
            children: [
              FeedScreen(isVisible: _tab == 0),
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
          // Posts going up in the background, top left like TikTok's.
          Positioned(
            left: 12,
            top: MediaQuery.paddingOf(context).top + 58,
            child: const PostProgressChips(),
          ),
        ],
      ),
      bottomNavigationBar: ValueListenableBuilder<bool>(
        valueListenable: feedClean,
        builder: (context, clean, bar) =>
            clean && _tab == 0 ? const SizedBox.shrink() : bar!,
        child: _BottomBar(
          selected: _tab,
          unread: unread + notifications,
          onTab: (t) {
            feedClean.value = false;
            setState(() => _tab = t);
          },
          onCreate: _openCreate,
        ),
      ),
    );
  }
}

/// The Cinema bottom bar: thin icons on the dark floor. The open tab is a
/// white pill with its name; "+" is a white ring.
class _BottomBar extends StatelessWidget {
  const _BottomBar({
    required this.selected,
    required this.unread,
    required this.onTab,
    required this.onCreate,
  });

  final int selected;
  final int unread;
  final ValueChanged<int> onTab;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 4, 16, bottom > 0 ? bottom : 10),
      child: SizedBox(
        height: 56,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _NavItem(
              label: 'Home',
              glyph: FliqGlyph.home,
              active: selected == 0,
              onTap: () => onTab(0),
            ),
            _NavItem(
              key: const Key('discover_tab'),
              label: 'Discover',
              glyph: FliqGlyph.discover,
              active: selected == 1,
              onTap: () => onTab(1),
            ),
            PressScale(
              key: const Key('create_button'),
              onTap: onCreate,
              child: Semantics(
                button: true,
                label: 'Create',
                child: Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 1.8),
                  ),
                  alignment: Alignment.center,
                  child: const FliqIcon(
                    FliqGlyph.plus,
                    size: 24,
                    strokeWidth: 2.4,
                  ),
                ),
              ),
            ),
            _NavItem(
              key: const Key('inbox_tab'),
              label: 'Inbox',
              glyph: FliqGlyph.chat,
              active: selected == 2,
              badge: unread,
              onTap: () => onTab(2),
            ),
            _NavItem(
              key: const Key('profile_tab'),
              label: 'Profile',
              glyph: FliqGlyph.user,
              active: selected == 3,
              onTap: () => onTab(3),
            ),
          ],
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    super.key,
    required this.label,
    required this.glyph,
    required this.active,
    required this.onTap,
    this.badge = 0,
  });

  final String label;
  final FliqGlyph glyph;
  final bool active;
  final VoidCallback onTap;
  final int badge;

  @override
  Widget build(BuildContext context) {
    Widget mark = FliqIcon(
      glyph,
      size: 24,
      color: active ? Colors.black : const Color(0xFFAAB0B6),
    );
    if (badge > 0) {
      mark = Badge(
        backgroundColor: FliqColors.danger,
        offset: const Offset(6, -6),
        label: Text(badge > 99 ? '99+' : '$badge'),
        child: mark,
      );
    }
    final item = Semantics(
      button: true,
      selected: active,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          height: 46,
          constraints: const BoxConstraints(minWidth: 46),
          padding: EdgeInsets.symmetric(horizontal: active ? 16 : 11),
          decoration: BoxDecoration(
            color: active ? Colors.white : Colors.white.withValues(alpha: 0),
            borderRadius: BorderRadius.circular(23),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              mark,
              if (active) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.fade,
                    style: const TextStyle(
                      color: Colors.black,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    // Gives way on narrow phones and with large text.
    return active ? Flexible(child: item) : item;
  }
}
