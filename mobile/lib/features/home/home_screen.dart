import '../proof/proof_screen.dart';
import '../cocreate/co_project_screen.dart';
import '../dna/lineage_screen.dart';

import 'dart:async';
import 'dart:ui' show ImageFilter;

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
import '../feed/format.dart';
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
          me: me,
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

/// The "Glass" bottom bar: a floating frosted pill with Home, Discover, the
/// gradient "+", Inbox and your picture. The open tab glows.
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
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(14, 0, 14, bottom > 0 ? bottom : 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(32),
          boxShadow: const [
            BoxShadow(
              color: Color(0x66000000),
              blurRadius: 30,
              offset: Offset(0, 10),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(32),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
            child: Container(
              height: 64,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: const Color(0x9916161E),
                borderRadius: BorderRadius.circular(32),
                border: Border.all(color: const Color(0x21FFFFFF)),
              ),
              child: Row(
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
                  Expanded(
                    child: Center(
                      child: PressScale(
                        key: const Key('create_button'),
                        onTap: onCreate,
                        child: Semantics(
                          button: true,
                          label: 'Create',
                          child: Container(
                            width: 48,
                            height: 42,
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  Color(0xFF7C3AED),
                                  FliqColors.magenta,
                                  FliqColors.cyan,
                                ],
                              ),
                              borderRadius: BorderRadius.circular(14),
                              boxShadow: [
                                BoxShadow(
                                  color: FliqColors.magenta.withValues(
                                    alpha: 0.45,
                                  ),
                                  blurRadius: 18,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                            ),
                            alignment: Alignment.center,
                            child: const FliqIcon(
                              FliqGlyph.plus,
                              size: 22,
                              strokeWidth: 2.6,
                            ),
                          ),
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
                    avatar: me == null
                        ? null
                        : Avatar(
                            url: me!.avatarUrl,
                            name: me!.displayName,
                            size: 24,
                          ),
                    onTap: () => onTab(3),
                  ),
                ],
              ),
            ),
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
    required this.glyph,
    required this.active,
    required this.onTap,
    this.badge = 0,
    this.avatar,
  });

  final String label;
  final FliqGlyph glyph;
  final bool active;
  final VoidCallback onTap;
  final int badge;
  final Widget? avatar;

  @override
  Widget build(BuildContext context) {
    Widget mark;
    if (avatar != null) {
      // Your picture, with a thin glowing ring when Profile is open.
      mark = Container(
        padding: const EdgeInsets.all(1.5),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: active ? fliqGlassGradient : null,
          color: active ? null : const Color(0x80FFFFFF),
        ),
        child: Opacity(opacity: active ? 1 : 0.8, child: avatar),
      );
    } else {
      // Active: filled with the brand gradient; inactive: muted outline.
      mark = active
          ? FliqIcon(
              glyph,
              size: 24,
              gradient: fliqGlassGradient,
              filled: glyph != FliqGlyph.discover,
            )
          : FliqIcon(glyph, size: 24, color: const Color(0xB3FFFFFF));
    }
    if (badge > 0) {
      mark = Badge(
        backgroundColor: FliqColors.danger,
        offset: const Offset(6, -6),
        label: Text(badge > 99 ? '99+' : '$badge'),
        child: mark,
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
          radius: 28,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const SizedBox(height: 7),
              AnimatedScale(
                scale: active ? 1.06 : 1,
                duration: const Duration(milliseconds: 180),
                child: SizedBox(height: 30, child: Center(child: mark)),
              ),
              const SizedBox(height: 4),
              // The glowing dot under the open tab.
              AnimatedOpacity(
                opacity: active ? 1 : 0,
                duration: const Duration(milliseconds: 180),
                child: Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: FliqColors.pink,
                    boxShadow: [
                      BoxShadow(
                        color: FliqColors.pink.withValues(alpha: 0.75),
                        blurRadius: 8,
                        spreadRadius: 1.5,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
