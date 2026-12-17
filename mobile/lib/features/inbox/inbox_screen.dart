import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/inbox.dart';
import '../../core/networking/api_exception.dart';
import '../../core/realtime/live_updates.dart';
import '../feed/format.dart';
import '../stories/story_tray.dart';
import '../profile/profile_screen.dart';
import 'chat_screen.dart';
import '../discover/search_screen.dart';
import '../../core/ui/fliq_widgets.dart';
import '../../core/ui/fliq_theme.dart';

/// The Inbox tab: Messages (chats) and Activity (notifications).
class InboxScreen extends StatefulWidget {
  const InboxScreen({
    super.key,
    required this.isVisible,
    this.activityRequests = 0,
  });
  final bool isVisible;

  /// When this goes up, the Activity tab opens (the feed's bell).
  final int activityRequests;

  @override
  State<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends State<InboxScreen>
    with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 2, vsync: this);
  List<ConversationSummary>? _chats;
  List<ConversationSummary> _requests = [];
  List<FliqNotification>? _activity;
  String? _error;
  StreamSubscription<LiveSignal>? _sub;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() {
      if (!_tabs.indexIsChanging && _tabs.index == 1) _markActivityRead();
    });
    _sub = context.read<LiveUpdates?>()?.signals.listen((s) {
      if (!mounted || !widget.isVisible) return;
      if (s.event == 'notification') {
        _loadActivity();
        if (_tabs.index == 1) _markActivityRead();
      } else {
        _loadChats();
      }
    });
    if (widget.isVisible) _loadAll();
  }

  @override
  void didUpdateWidget(InboxScreen old) {
    super.didUpdateWidget(old);
    if (widget.isVisible && !old.isVisible) {
      _loadAll();
      if (_tabs.index == 1) _markActivityRead();
    }
    if (widget.activityRequests != old.activityRequests) {
      _tabs.animateTo(1);
      _markActivityRead();
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _tabs.dispose();
    super.dispose();
  }

  void _loadAll() {
    _loaded = true;
    _loadChats();
    _loadActivity();
  }

  Future<void> _loadChats() async {
    final api = context.read<FliqApi>();
    final myId = context.read<AuthState>().user?.id;
    try {
      final results = await Future.wait([
        api.conversations(myId: myId),
        api.conversations(tab: 'requests', myId: myId),
      ]);
      if (!mounted) return;
      setState(() {
        _chats = results[0];
        _requests = results[1];
        _error = null;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _loadActivity() async {
    try {
      final items = await context.read<FliqApi>().notifications();
      if (mounted) setState(() => _activity = items);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _markActivityRead() async {
    final live = context.read<LiveUpdates?>();
    if ((live?.counts.notifications ?? 1) == 0) return;
    try {
      await context.read<FliqApi>().markAllNotificationsRead();
      await live?.refreshCounts();
    } on ApiException {
      // Not important enough to bother the person.
    }
  }

  Future<void> _openChat(ConversationSummary c) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          conversationId: c.id,
          title: c.title,
          username: c.isGroup ? null : c.user?.username,
          avatarUrl: c.avatarUrl,
        ),
      ),
    );
    if (mounted) _loadChats();
  }

  @override
  Widget build(BuildContext context) {
    final counts = context.select<LiveUpdates?, UnreadCounts>(
      (l) => l?.counts ?? const UnreadCounts(),
    );
    // Laid out like the website's Inbox: big title, new-message button,
    // and left-aligned tabs with a white underline.
    return Scaffold(
      backgroundColor: FliqColors.background,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Inbox',
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('new_message_button'),
                    tooltip: 'New message',
                    icon: const Icon(Icons.edit_square, size: 26),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const SearchScreen(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            DecoratedBox(
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: FliqColors.border)),
              ),
              child: TabBar(
                controller: _tabs,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                indicatorColor: Colors.white,
                indicatorSize: TabBarIndicatorSize.label,
                dividerHeight: 0,
                labelColor: Colors.white,
                unselectedLabelColor: FliqColors.muted2,
                labelStyle: const TextStyle(
                  fontFamily: FliqTheme.fontFamily,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
                tabs: [
                  Tab(child: _TabLabel('Messages', counts.messages)),
                  Tab(child: _TabLabel('Activity', counts.notifications)),
                ],
              ),
            ),
            Expanded(
              child: !_loaded
                  ? const SizedBox()
                  : TabBarView(
                      controller: _tabs,
                      children: [_messagesTab(), _activityTab()],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _messagesTab() {
    final chats = _chats;
    if (chats == null) {
      return _error != null
          ? EmptyState(
              icon: Icons.wifi_off_rounded,
              title: "Couldn't load messages",
              message: _error,
              actionLabel: 'Try again',
              onAction: _loadChats,
            )
          : const SkeletonList();
    }
    final rows = [
      ..._requests.map((c) => (c, true)),
      ...chats.map((c) => (c, false)),
    ];
    if (rows.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadChats,
        child: ListView(
          children: const [
            StoryTray(),
            SizedBox(height: 40),
            EmptyState(
              icon: Icons.chat_bubble_outline_rounded,
              title: 'No messages yet',
              message:
                  "Open someone's profile and tap Message to start a chat.",
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _loadChats,
      child: ListView.builder(
        itemCount: rows.length + 1,
        itemBuilder: (_, index) {
          if (index == 0) return const StoryTray();
          final (c, isRequest) = rows[index - 1];
          final unread = c.unreadCount > 0;
          return ListTile(
            key: Key('chat_${c.id}'),
            onTap: () => _openChat(c),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 4,
            ),
            leading: Stack(
              children: [
                Avatar(
                  url: c.avatarUrl,
                  name: c.title,
                  size: 56,
                  verified: c.user?.isVerified ?? false,
                ),
                if (c.online)
                  Positioned(
                    right: 2,
                    bottom: 2,
                    child: Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        color: FliqColors.success,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.black, width: 2.5),
                      ),
                    ),
                  ),
              ],
            ),
            title: Row(
              children: [
                Flexible(
                  child: Text(
                    c.title,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (c.muted)
                  const Padding(
                    padding: EdgeInsets.only(left: 4),
                    child: Icon(
                      Icons.volume_off_rounded,
                      key: Key('chat_muted_icon'),
                      size: 15,
                      color: FliqColors.muted2,
                    ),
                  ),
              ],
            ),
            subtitle: Text(
              isRequest
                  ? 'Message request'
                  : '${c.lastFromMe ? 'You: ' : ''}${c.lastText ?? ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                color: unread ? Colors.white : FliqColors.muted,
              ),
            ),
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (c.lastAt != null)
                  Text(
                    timeAgo(c.lastAt!),
                    style: const TextStyle(
                      color: FliqColors.muted,
                      fontSize: 12,
                    ),
                  ),
                if (unread) ...[
                  const SizedBox(height: 4),
                  _Dot(count: c.unreadCount, muted: c.muted),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _activityTab() {
    final items = _activity;
    if (items == null) {
      return _error != null
          ? EmptyState(
              icon: Icons.wifi_off_rounded,
              title: "Couldn't load activity",
              message: _error,
              actionLabel: 'Try again',
              onAction: _loadActivity,
            )
          : const SkeletonList();
    }
    if (items.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadActivity,
        child: ListView(
          children: const [
            SizedBox(height: 160),
            EmptyState(
              icon: Icons.notifications_none_rounded,
              title: 'No activity yet',
              message: 'Likes, comments and new followers show up here.',
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _loadActivity,
      child: ListView.builder(
        itemCount: items.length,
        itemBuilder: (_, i) {
          final n = items[i];
          final actor = n.actor;
          return ListTile(
            tileColor: n.isRead ? null : const Color(0x148B5CF6),
            onTap: actor == null
                ? null
                : () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ProfileScreen(username: actor.username),
                    ),
                  ),
            leading: Avatar(
              url: actor?.avatarUrl,
              name: actor?.displayName ?? 'Fliq',
              size: 48,
            ),
            title: Text(
              n.sentence,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              timeAgo(n.createdAt),
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
            trailing: n.videoThumb == null
                ? null
                : ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: Image.network(
                      n.videoThumb!,
                      width: 40,
                      height: 54,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) =>
                          const SizedBox(width: 40, height: 54),
                    ),
                  ),
          );
        },
      ),
    );
  }
}

class _TabLabel extends StatelessWidget {
  const _TabLabel(this.text, this.count);
  final String text;
  final int count;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(text),
      if (count > 0) ...[const SizedBox(width: 6), _Dot(count: count)],
    ],
  );
}

class _Dot extends StatelessWidget {
  const _Dot({required this.count, this.muted = false});
  final int count;

  /// Grey for muted chats, like Telegram.
  final bool muted;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      color: muted ? FliqColors.muted2 : FliqColors.magenta,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(
      count > 99 ? '99+' : '$count',
      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
    ),
  );
}
