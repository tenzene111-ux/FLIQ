import '../family/family_screen.dart';
import '../dream/dream_screen.dart';
import '../spot/spot_detail_screen.dart';
import '../events/event_screen.dart';
import '../opportunity/contract_screen.dart';
import '../opportunity/listing_screen.dart';
import '../proof/proof_screen.dart';
import '../cocreate/co_project_screen.dart';
import '../dna/lineage_screen.dart';
import '../future/capsule_screen.dart';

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
import 'inbox_organise.dart';
import '../discover/search_screen.dart';
import '../../core/ui/fliq_icons.dart';
import '../../core/ui/fliq_widgets.dart';
import '../../core/ui/fliq_theme.dart';
import '../portals/journey_screen.dart';
import '../portals/portal_screen.dart';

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
  int _archivedCount = 0;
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
        api
            .conversations(tab: 'archived', myId: myId)
            .catchError((Object _) => <ConversationSummary>[]),
      ]);
      if (!mounted) return;
      setState(() {
        _chats = results[0];
        _requests = results[1];
        _archivedCount = results[2].length;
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
    await openSummary(context, c);
    if (mounted) _loadChats();
  }

  Future<void> _push(Widget screen) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
    if (mounted) _loadChats();
  }

  /// The pencil button: a new chat, a new group or Saved Messages.
  Future<void> _newMenu() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF15151D),
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const Key('new_chat'),
              leading: const Icon(Icons.person_outline_rounded),
              title: const Text('New message'),
              onTap: () => Navigator.of(sheet).pop('chat'),
            ),
            ListTile(
              key: const Key('new_group'),
              leading: const Icon(Icons.group_add_outlined),
              title: const Text('New group'),
              onTap: () => Navigator.of(sheet).pop('group'),
            ),
            ListTile(
              key: const Key('new_channel'),
              leading: const Icon(Icons.campaign_outlined),
              title: const Text('New channel'),
              onTap: () => Navigator.of(sheet).pop('channel'),
            ),
            ListTile(
              key: const Key('find_channels'),
              leading: const Icon(Icons.travel_explore_rounded),
              title: const Text('Find channels'),
              onTap: () => Navigator.of(sheet).pop('find'),
            ),
            ListTile(
              key: const Key('open_saved'),
              leading: const Icon(Icons.bookmark_outline_rounded),
              title: const Text('Saved Messages'),
              onTap: () => Navigator.of(sheet).pop('saved'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'chat':
        await _push(const SearchScreen());
      case 'group':
        await _push(const NewGroupScreen());
      case 'channel':
        await _push(const NewChannelScreen());
      case 'find':
        await _push(const ChannelSearchScreen());
      case 'saved':
        await openSavedMessages(context);
        if (mounted) _loadChats();
    }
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
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('inbox_search'),
                    tooltip: 'Search messages',
                    icon: const FliqIcon(FliqGlyph.search, size: 24),
                    onPressed: () => _push(const MessageSearchScreen()),
                  ),
                  IconButton(
                    key: const Key('new_message_button'),
                    tooltip: 'New message',
                    icon: const FliqIcon(FliqGlyph.edit, size: 24),
                    onPressed: _newMenu,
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
    if (rows.isEmpty && _archivedCount == 0) {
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
    final archivedRow = _archivedCount == 0 ? 0 : 1;
    return RefreshIndicator(
      onRefresh: _loadChats,
      child: ListView.builder(
        itemCount: rows.length + 1 + archivedRow,
        itemBuilder: (_, index) {
          if (index == 0) return const StoryTray();
          if (archivedRow == 1 && index == 1) {
            return ListTile(
              key: const Key('archived_row'),
              leading: const CircleAvatar(
                radius: 28,
                backgroundColor: FliqColors.surface3,
                child: Icon(Icons.archive_outlined, color: Colors.white70),
              ),
              title: const Text(
                'Archived chats',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              trailing: Text(
                '$_archivedCount',
                style: const TextStyle(color: FliqColors.muted),
              ),
              onTap: () => _push(const ArchivedChatsScreen()),
            );
          }
          final (c, isRequest) = rows[index - 1 - archivedRow];
          return ConversationTile(
            key: Key('chat_${c.id}'),
            chat: c,
            isRequest: isRequest,
            onTap: () => _openChat(c),
            onLongPress: isRequest
                ? null
                : () async {
                    if (await showChatActions(context, c) && mounted) {
                      _loadChats();
                    }
                  },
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
            onTap: n.type == 'family'
                ? () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const FamilyScreen()),
                  )
                : n.spotCode != null
                ? () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => SpotDetailScreen(code: n.spotCode!),
                    ),
                  )
                : n.dreamCode != null
                ? () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => DreamScreen(code: n.dreamCode!),
                    ),
                  )
                : n.opportunityLink != null
                ? () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => n.opportunityLink!.path == 'k'
                          ? ContractScreen(code: n.opportunityLink!.code)
                          : ListingScreen(code: n.opportunityLink!.code),
                    ),
                  )
                : n.eventCode != null
                ? () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => EventScreen(code: n.eventCode!),
                    ),
                  )
                : n.portalLink != null
                ? () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => n.portalLink!.path == 'j'
                          ? JourneyScreen(code: n.portalLink!.code)
                          : PortalScreen(code: n.portalLink!.code),
                    ),
                  )
                : n.coProjectId != null
                ? () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          CoProjectScreen(projectId: n.coProjectId!),
                    ),
                  )
                : n.isProof
                ? () => Navigator.of(
                    context,
                  ).push(MaterialPageRoute(builder: (_) => const ProofScreen()))
                : n.isDna && n.videoId != null
                ? () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => LineageScreen(videoId: n.videoId!),
                    ),
                  )
                : n.capsuleId != null
                ? () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => CapsuleScreen(capsuleId: n.capsuleId!),
                    ),
                  )
                : actor == null
                ? null
                : () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ProfileScreen(username: actor.username),
                    ),
                  ),
            leading: n.isDna && actor == null
                ? const CircleAvatar(
                    radius: 24,
                    backgroundColor: FliqColors.purple,
                    child: Icon(
                      Icons.account_tree_rounded,
                      color: Colors.white,
                    ),
                  )
                : n.isProof && actor == null
                ? const CircleAvatar(
                    radius: 24,
                    backgroundColor: FliqColors.purple,
                    child: Icon(
                      Icons.workspace_premium_rounded,
                      color: Colors.white,
                    ),
                  )
                : n.capsuleId != null && actor == null
                ? const CircleAvatar(
                    radius: 24,
                    backgroundColor: FliqColors.purple,
                    child: Icon(Icons.lock_open_rounded, color: Colors.white),
                  )
                : Avatar(
                    url: actor?.avatarUrl,
                    name: actor?.displayName ?? 'Fliq',
                    size: 48,
                  ),
            title: Text(
              n.sentence,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400),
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
      if (count > 0) ...[const SizedBox(width: 6), UnreadDot(count: count)],
    ],
  );
}
