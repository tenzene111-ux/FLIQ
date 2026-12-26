import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/fliq_user.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/inbox.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/format.dart';
import 'chat_screen.dart';

// Telegram-style organising: chat rows with pin / archive / mute, Archived
// chats, message search, forwarding, Saved Messages and group chats.

void _toast(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

/// Opens a chat from the inbox, search or a new group.
Future<void> openChat(
  BuildContext context, {
  required String conversationId,
  required String title,
  String? username,
  String? avatarUrl,
  bool isGroup = false,
  bool isSaved = false,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => ChatScreen(
      conversationId: conversationId,
      title: title,
      username: isGroup || isSaved ? null : username,
      avatarUrl: avatarUrl,
      isGroup: isGroup,
      isSaved: isSaved,
    ),
  ),
);

Future<void> openSummary(BuildContext context, ConversationSummary c) =>
    openChat(
      context,
      conversationId: c.id,
      title: c.title,
      username: c.user?.username,
      avatarUrl: c.avatarUrl,
      isGroup: c.isGroup,
      isSaved: c.isSaved,
    );

/// Opens (or makes) your private Saved Messages chat.
Future<void> openSavedMessages(BuildContext context) async {
  try {
    final id = await context.read<FliqApi>().savedMessages();
    if (!context.mounted) return;
    await openChat(
      context,
      conversationId: id,
      title: 'Saved Messages',
      isSaved: true,
    );
  } on ApiException catch (e) {
    if (context.mounted) _toast(context, e.message);
  }
}

/// The round bookmark picture used for Saved Messages.
class SavedAvatar extends StatelessWidget {
  const SavedAvatar({super.key, this.size = 56});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: const BoxDecoration(
      shape: BoxShape.circle,
      gradient: FliqColors.brandGradient,
    ),
    child: Icon(Icons.bookmark_rounded, color: Colors.white, size: size * 0.5),
  );
}

/// A picture for a chat: Saved Messages, a group, or the other person.
Widget chatAvatar(ConversationSummary c, {double size = 56}) {
  if (c.isSaved) return SavedAvatar(size: size);
  return Avatar(
    url: c.avatarUrl,
    name: c.title,
    size: size,
    verified: c.user?.isVerified ?? false,
  );
}

/// One row in the chat list.
class ConversationTile extends StatelessWidget {
  const ConversationTile({
    super.key,
    required this.chat,
    required this.onTap,
    this.onLongPress,
    this.isRequest = false,
  });

  final ConversationSummary chat;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool isRequest;

  @override
  Widget build(BuildContext context) {
    final c = chat;
    final unread = c.unreadCount > 0;
    return ListTile(
      onTap: onTap,
      onLongPress: onLongPress,
      tileColor: c.pinned ? const Color(0x0DFFFFFF) : null,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: Stack(
        children: [
          chatAvatar(c),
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
          if (c.isGroup)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Icon(
                c.isChannel ? Icons.campaign_rounded : Icons.group_rounded,
                size: 16,
                color: FliqColors.muted2,
              ),
            ),
          Flexible(
            child: Text(
              c.title,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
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
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (c.pinned)
                const Padding(
                  padding: EdgeInsets.only(right: 4),
                  child: Icon(
                    Icons.push_pin_rounded,
                    key: Key('chat_pinned_icon'),
                    size: 13,
                    color: FliqColors.muted2,
                  ),
                ),
              if (c.lastAt != null)
                Text(
                  timeAgo(c.lastAt!),
                  style: const TextStyle(color: FliqColors.muted, fontSize: 12),
                ),
            ],
          ),
          const SizedBox(height: 4),
          if (unread) UnreadDot(count: c.unreadCount, muted: c.muted),
        ],
      ),
    );
  }
}

/// The unread count bubble (grey for muted chats, like Telegram).
class UnreadDot extends StatelessWidget {
  const UnreadDot({super.key, required this.count, this.muted = false});
  final int count;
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

/// Long-press on a chat row: pin, archive or mute it. Returns true if the
/// chat changed, so the list can reload.
Future<bool> showChatActions(
  BuildContext context,
  ConversationSummary c,
) async {
  final choice = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: const Color(0xFF15151D),
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
            child: Text(
              c.title,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          if (!c.archived)
            ListTile(
              key: const Key('chat_action_pin'),
              leading: Icon(
                c.pinned ? Icons.push_pin_outlined : Icons.push_pin_rounded,
              ),
              title: Text(c.pinned ? 'Unpin' : 'Pin to top'),
              onTap: () => Navigator.of(sheet).pop('pin'),
            ),
          ListTile(
            key: const Key('chat_action_archive'),
            leading: Icon(
              c.archived ? Icons.unarchive_outlined : Icons.archive_outlined,
            ),
            title: Text(c.archived ? 'Unarchive' : 'Archive'),
            onTap: () => Navigator.of(sheet).pop('archive'),
          ),
          if (!c.isSaved)
            ListTile(
              key: const Key('chat_action_mute'),
              leading: Icon(
                c.muted
                    ? Icons.notifications_active_outlined
                    : Icons.notifications_off_outlined,
              ),
              title: Text(c.muted ? 'Unmute' : 'Mute'),
              onTap: () => Navigator.of(sheet).pop('mute'),
            ),
        ],
      ),
    ),
  );
  if (choice == null || !context.mounted) return false;
  final api = context.read<FliqApi>();
  try {
    switch (choice) {
      case 'pin':
        await api.pinChat(c.id, !c.pinned);
      case 'archive':
        await api.archiveChat(c.id, !c.archived);
        if (context.mounted) {
          _toast(context, c.archived ? 'Moved back to chats' : 'Archived');
        }
      case 'mute':
        await api.muteChat(c.id, !c.muted);
    }
    return true;
  } on ApiException catch (e) {
    if (context.mounted) _toast(context, e.message);
    return false;
  }
}

/// Chats you archived. New messages bring a chat back unless it's muted.
class ArchivedChatsScreen extends StatefulWidget {
  const ArchivedChatsScreen({super.key});

  @override
  State<ArchivedChatsScreen> createState() => _ArchivedChatsScreenState();
}

class _ArchivedChatsScreenState extends State<ArchivedChatsScreen> {
  List<ConversationSummary>? _chats;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final chats = await context.read<FliqApi>().conversations(
        tab: 'archived',
        myId: context.read<AuthState>().user?.id,
      );
      if (mounted) setState(() => _chats = chats);
    } on ApiException catch (e) {
      if (mounted) _toast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chats = _chats;
    return Scaffold(
      appBar: AppBar(title: const Text('Archived chats')),
      body: chats == null
          ? const SkeletonList()
          : chats.isEmpty
          ? const EmptyState(
              icon: Icons.archive_outlined,
              title: 'No archived chats',
              message: 'Long-press a chat and choose Archive to tuck it here.',
            )
          : ListView(
              children: [
                for (final c in chats)
                  ConversationTile(
                    key: Key('archived_${c.id}'),
                    chat: c,
                    onTap: () async {
                      await openSummary(context, c);
                      if (mounted) _load();
                    },
                    onLongPress: () async {
                      if (await showChatActions(context, c) && mounted) {
                        _load();
                      }
                    },
                  ),
              ],
            ),
    );
  }
}

/// Searches the words in your messages: everywhere, or in one chat.
class MessageSearchScreen extends StatefulWidget {
  const MessageSearchScreen({super.key, this.conversationId, this.chatTitle});
  final String? conversationId;
  final String? chatTitle;

  @override
  State<MessageSearchScreen> createState() => _MessageSearchScreenState();
}

class _MessageSearchScreenState extends State<MessageSearchScreen> {
  final _input = TextEditingController();
  Timer? _debounce;
  List<MessageSearchHit> _hits = [];
  bool _searched = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _input.dispose();
    super.dispose();
  }

  void _changed(String q) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => _search(q));
  }

  Future<void> _search(String q) async {
    if (q.trim().length < 2) {
      setState(() {
        _hits = [];
        _searched = false;
      });
      return;
    }
    try {
      final hits = await context.read<FliqApi>().searchMessages(
        q.trim(),
        conversationId: widget.conversationId,
      );
      if (mounted) {
        setState(() {
          _hits = hits;
          _searched = true;
        });
      }
    } on ApiException catch (e) {
      if (mounted) _toast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          key: const Key('message_search_input'),
          controller: _input,
          autofocus: true,
          onChanged: _changed,
          onSubmitted: _search,
          decoration: InputDecoration(
            hintText: widget.chatTitle == null
                ? 'Search messages'
                : 'Search in ${widget.chatTitle}',
            border: InputBorder.none,
          ),
        ),
      ),
      body: _hits.isEmpty
          ? Center(
              child: Text(
                _searched ? 'No messages found' : 'Type at least 2 letters',
                style: const TextStyle(color: FliqColors.muted),
              ),
            )
          : ListView(
              children: [
                for (final h in _hits)
                  ListTile(
                    key: Key('search_hit_${h.messageId}'),
                    leading: Avatar(
                      url: h.sender?.avatarUrl,
                      name: h.sender?.displayName ?? h.chatName,
                      size: 44,
                    ),
                    title: Text(
                      widget.conversationId == null
                          ? h.chatName
                          : (h.sender?.displayName ?? ''),
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      h.text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Text(
                      timeAgo(h.createdAt),
                      style: const TextStyle(
                        fontSize: 12,
                        color: FliqColors.muted,
                      ),
                    ),
                    onTap: () {
                      if (widget.conversationId != null) {
                        Navigator.of(context).pop(h.messageId);
                        return;
                      }
                      openChat(
                        context,
                        conversationId: h.conversationId,
                        title: h.chatName,
                        isSaved: h.chatName == 'Saved Messages',
                      );
                    },
                  ),
              ],
            ),
    );
  }
}

/// Picks chats to forward a message to, then sends it.
Future<void> forwardMessage(BuildContext context, ChatMessage message) async {
  final api = context.read<FliqApi>();
  final myId = context.read<AuthState>().user?.id;
  List<ConversationSummary> chats;
  try {
    chats = await api.conversations(myId: myId);
  } on ApiException catch (e) {
    if (context.mounted) _toast(context, e.message);
    return;
  }
  if (!context.mounted) return;
  final picked = await showModalBottomSheet<List<String>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF15151D),
    builder: (_) => _ForwardSheet(chats: chats),
  );
  if (picked == null || picked.isEmpty || !context.mounted) return;
  try {
    final n = await api.forwardMessage(message.id, picked);
    if (context.mounted) {
      _toast(context, n == 1 ? 'Forwarded' : 'Forwarded to $n chats');
    }
  } on ApiException catch (e) {
    if (context.mounted) _toast(context, e.message);
  }
}

class _ForwardSheet extends StatefulWidget {
  const _ForwardSheet({required this.chats});
  final List<ConversationSummary> chats;

  @override
  State<_ForwardSheet> createState() => _ForwardSheetState();
}

class _ForwardSheetState extends State<_ForwardSheet> {
  final _picked = <String>{};

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Forward to…',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  for (final c in widget.chats)
                    CheckboxListTile(
                      key: Key('forward_${c.id}'),
                      value: _picked.contains(c.id),
                      onChanged: (v) => setState(
                        () => v == true
                            ? (_picked.length < 10 ? _picked.add(c.id) : null)
                            : _picked.remove(c.id),
                      ),
                      secondary: chatAvatar(c, size: 40),
                      title: Text(c.title, overflow: TextOverflow.ellipsis),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const Key('forward_send'),
                  onPressed: _picked.isEmpty
                      ? null
                      : () => Navigator.of(context).pop(_picked.toList()),
                  child: Text(
                    _picked.isEmpty ? 'Pick chats' : 'Send (${_picked.length})',
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Picks people by searching their names (used for new groups and adding
/// members). Returns their usernames.
class PeoplePicker extends StatefulWidget {
  const PeoplePicker({
    super.key,
    required this.onChanged,
    this.exclude = const {},
    this.suggestions = const [],
  });

  final ValueChanged<List<FliqUser>> onChanged;
  final Set<String> exclude;

  /// People shown before searching (your chats).
  final List<FliqUser> suggestions;

  @override
  State<PeoplePicker> createState() => _PeoplePickerState();
}

class _PeoplePickerState extends State<PeoplePicker> {
  final _input = TextEditingController();
  final _picked = <String, FliqUser>{};
  List<FliqUser> _results = [];
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _input.dispose();
    super.dispose();
  }

  void _search(String q) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      if (q.trim().isEmpty) {
        setState(() => _results = []);
        return;
      }
      try {
        final r = await context.read<FliqApi>().search(q.trim());
        if (mounted)
          setState(() => _results = r.users.map((c) => c.user).toList());
      } catch (_) {}
    });
  }

  void _toggle(FliqUser u) {
    setState(() {
      if (_picked.remove(u.username) == null) _picked[u.username] = u;
    });
    widget.onChanged(_picked.values.toList());
  }

  @override
  Widget build(BuildContext context) {
    final list = (_input.text.trim().isEmpty ? widget.suggestions : _results)
        .where((u) => !widget.exclude.contains(u.username))
        .toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: TextField(
            key: const Key('people_search'),
            controller: _input,
            onChanged: _search,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search people',
            ),
          ),
        ),
        if (_picked.isNotEmpty)
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final u in _picked.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: InputChip(
                      label: Text(u.displayName),
                      onDeleted: () => _toggle(u),
                    ),
                  ),
              ],
            ),
          ),
        Expanded(
          child: ListView(
            children: [
              for (final u in list)
                CheckboxListTile(
                  key: Key('person_${u.username}'),
                  value: _picked.containsKey(u.username),
                  onChanged: (_) => _toggle(u),
                  secondary: Avatar(
                    url: u.avatarUrl,
                    name: u.displayName,
                    size: 40,
                  ),
                  title: Text(u.displayName),
                  subtitle: Text('@${u.username}'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Your one-to-one chats' people, as suggestions for groups.
Future<List<FliqUser>> chatPeople(BuildContext context) async {
  try {
    final chats = await context.read<FliqApi>().conversations();
    return [
      for (final c in chats)
        if (!c.isGroup && !c.isSaved && c.user != null) c.user!,
    ];
  } catch (_) {
    return [];
  }
}

/// Name a group and pick at least 2 people.
class NewGroupScreen extends StatefulWidget {
  const NewGroupScreen({super.key});

  @override
  State<NewGroupScreen> createState() => _NewGroupScreenState();
}

class _NewGroupScreenState extends State<NewGroupScreen> {
  final _name = TextEditingController();
  List<FliqUser> _people = [];
  List<FliqUser> _suggestions = [];
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    chatPeople(context).then((p) {
      if (mounted) setState(() => _suggestions = p);
    });
    _name.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _ready => _name.text.trim().isNotEmpty && _people.length >= 2;

  Future<void> _create() async {
    setState(() => _saving = true);
    try {
      final name = _name.text.trim();
      final id = await context.read<FliqApi>().createGroup(
        name,
        _people.map((u) => u.username).toList(),
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      await openChat(context, conversationId: id, title: name, isGroup: true);
    } on ApiException catch (e) {
      if (mounted) _toast(context, e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('New group'),
        actions: [
          TextButton(
            key: const Key('group_create'),
            onPressed: _ready && !_saving ? _create : null,
            child: const Text('Create'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: TextField(
              key: const Key('group_name'),
              controller: _name,
              maxLength: 60,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.group_rounded),
                hintText: 'Group name',
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              _people.length >= 2
                  ? '${_people.length} people'
                  : 'Pick at least 2 people',
              style: const TextStyle(color: FliqColors.muted),
            ),
          ),
          Expanded(
            child: PeoplePicker(
              suggestions: _suggestions,
              onChanged: (p) => setState(() => _people = p),
            ),
          ),
        ],
      ),
    );
  }
}

/// A group's name, members and admin tools. Pops 'left' after leaving.
class GroupInfoScreen extends StatefulWidget {
  const GroupInfoScreen({super.key, required this.conversationId});
  final String conversationId;

  @override
  State<GroupInfoScreen> createState() => _GroupInfoScreenState();
}

class _GroupInfoScreenState extends State<GroupInfoScreen> {
  ChatDetails? _d;

  FliqApi get _api => context.read<FliqApi>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await _api.chatDetails(widget.conversationId);
      if (mounted) setState(() => _d = d);
    } on ApiException catch (e) {
      if (mounted) _toast(context, e.message);
    }
  }

  Future<void> _run(Future<void> Function() action, [String? done]) async {
    try {
      await action();
      if (done != null && mounted) _toast(context, done);
      await _load();
    } on ApiException catch (e) {
      if (mounted) _toast(context, e.message);
    }
  }

  Future<void> _rename() async {
    final controller = TextEditingController(text: _d?.name ?? '');
    final name = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Group name'),
        content: TextField(
          key: const Key('group_rename_input'),
          controller: controller,
          maxLength: 60,
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('group_rename_save'),
            onPressed: () => Navigator.of(dialog).pop(controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    await _run(() => _api.renameGroup(widget.conversationId, name));
  }

  Future<void> _addPeople() async {
    final existing = <String>{
      for (final m in _d?.members ?? const <GroupMember>[]) m.user.username,
    };
    final suggestions = await chatPeople(context);
    if (!mounted) return;
    var picked = <FliqUser>[];
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF15151D),
      builder: (sheet) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheet).height * 0.75,
          child: Column(
            children: [
              Expanded(
                child: PeoplePicker(
                  exclude: existing,
                  suggestions: suggestions,
                  onChanged: (p) => picked = p,
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    key: const Key('add_members_done'),
                    onPressed: () => Navigator.of(sheet).pop(true),
                    child: const Text('Add'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true || picked.isEmpty) return;
    await _run(
      () => _api.addGroupMembers(
        widget.conversationId,
        picked.map((u) => u.username).toList(),
      ),
      'Added',
    );
  }

  Future<void> _memberActions(GroupMember m) async {
    final d = _d!;
    final isOwner = d.myRole == 'owner';
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF15151D),
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isOwner && m.role != 'owner')
              ListTile(
                key: const Key('member_toggle_admin'),
                leading: const Icon(Icons.shield_outlined),
                title: Text(m.role == 'admin' ? 'Remove admin' : 'Make admin'),
                onTap: () => Navigator.of(sheet).pop('admin'),
              ),
            if (m.role != 'owner' && (isOwner || m.role == 'member'))
              ListTile(
                key: const Key('member_remove'),
                leading: const Icon(
                  Icons.person_remove_outlined,
                  color: Colors.redAccent,
                ),
                title: const Text(
                  'Remove from group',
                  style: TextStyle(color: Colors.redAccent),
                ),
                onTap: () => Navigator.of(sheet).pop('remove'),
              ),
          ],
        ),
      ),
    );
    if (choice == 'admin') {
      await _run(
        () => _api.setGroupRole(
          widget.conversationId,
          m.user.id,
          m.role == 'admin' ? 'member' : 'admin',
        ),
      );
    } else if (choice == 'remove') {
      await _run(
        () => _api.removeGroupMember(widget.conversationId, m.user.id),
        'Removed',
      );
    }
  }

  Future<void> _leave() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Leave this group?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('group_leave_confirm'),
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    try {
      await _api.leaveGroup(widget.conversationId);
      if (mounted) Navigator.of(context).pop('left');
    } on ApiException catch (e) {
      if (mounted) _toast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    return Scaffold(
      appBar: AppBar(
        title: Text(d?.isChannel ?? false ? 'Channel info' : 'Group info'),
      ),
      body: d == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                const SizedBox(height: 16),
                Center(
                  child: Avatar(
                    url: d.avatarUrl,
                    name: d.name ?? 'Group',
                    size: 84,
                  ),
                ),
                const SizedBox(height: 10),
                Center(
                  child: Text(
                    d.name ?? 'Group',
                    key: const Key('group_info_name'),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Center(
                  child: Text(
                    d.isChannel
                        ? '${d.members.length} subscribers'
                        : '${d.members.length} members',
                    style: const TextStyle(color: FliqColors.muted),
                  ),
                ),
                const SizedBox(height: 12),
                if (d.canManage) ...[
                  ListTile(
                    key: const Key('group_rename'),
                    leading: const Icon(Icons.edit_outlined),
                    title: const Text('Change group name'),
                    onTap: _rename,
                  ),
                  ListTile(
                    key: const Key('group_add_members'),
                    leading: const Icon(Icons.person_add_alt_1_outlined),
                    title: const Text('Add people'),
                    onTap: _addPeople,
                  ),
                ],
                const Divider(),
                for (final m in d.members)
                  ListTile(
                    key: Key('member_${m.user.username}'),
                    leading: Avatar(
                      url: m.user.avatarUrl,
                      name: m.user.displayName,
                      size: 42,
                    ),
                    title: Text(
                      m.isMe
                          ? '${m.user.displayName} (you)'
                          : m.user.displayName,
                    ),
                    subtitle: Text('@${m.user.username}'),
                    trailing: m.role == 'member'
                        ? null
                        : Text(
                            m.role == 'owner' ? 'Owner' : 'Admin',
                            style: const TextStyle(color: FliqColors.cyan),
                          ),
                    onTap: d.canManage && !m.isMe && m.role != 'owner'
                        ? () => _memberActions(m)
                        : null,
                  ),
                const Divider(),
                ListTile(
                  key: const Key('group_leave'),
                  leading: const Icon(
                    Icons.logout_rounded,
                    color: Colors.redAccent,
                  ),
                  title: Text(
                    d.isChannel ? 'Leave channel' : 'Leave group',
                    style: const TextStyle(color: Colors.redAccent),
                  ),
                  onTap: _leave,
                ),
              ],
            ),
    );
  }
}

/// Start a channel: you (and admins you choose) post, others read.
class NewChannelScreen extends StatefulWidget {
  const NewChannelScreen({super.key});

  @override
  State<NewChannelScreen> createState() => _NewChannelScreenState();
}

class _NewChannelScreenState extends State<NewChannelScreen> {
  final _name = TextEditingController();
  final _about = TextEditingController();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    _about.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    setState(() => _saving = true);
    try {
      final name = _name.text.trim();
      final about = _about.text.trim();
      final id = await context.read<FliqApi>().createChannel(
        name,
        description: about.isEmpty ? null : about,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      await openChat(context, conversationId: id, title: name, isGroup: true);
    } on ApiException catch (e) {
      if (mounted) _toast(context, e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('New channel'),
      actions: [
        TextButton(
          key: const Key('channel_create'),
          onPressed: _name.text.trim().isEmpty || _saving ? null : _create,
          child: const Text('Create'),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          key: const Key('channel_name'),
          controller: _name,
          maxLength: 60,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.campaign_rounded),
            hintText: 'Channel name',
          ),
        ),
        TextField(
          key: const Key('channel_about'),
          controller: _about,
          maxLength: 255,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: 'What is it about? (optional)',
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Anyone can find and join your channel. Only you and admins you '
          'choose can post.',
          style: TextStyle(color: FliqColors.muted),
        ),
      ],
    ),
  );
}

/// Find channels by name and join them.
class ChannelSearchScreen extends StatefulWidget {
  const ChannelSearchScreen({super.key});

  @override
  State<ChannelSearchScreen> createState() => _ChannelSearchScreenState();
}

class _ChannelSearchScreenState extends State<ChannelSearchScreen> {
  final _input = TextEditingController();
  Timer? _debounce;
  List<ChannelCard>? _channels;

  @override
  void initState() {
    super.initState();
    _search('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _input.dispose();
    super.dispose();
  }

  Future<void> _search(String q) async {
    try {
      final r = await context.read<FliqApi>().channels(q: q.trim());
      if (mounted) setState(() => _channels = r);
    } on ApiException catch (e) {
      if (mounted) _toast(context, e.message);
    }
  }

  Future<void> _open(ChannelCard c) async {
    try {
      if (!c.joined) await context.read<FliqApi>().joinChannel(c.id);
      if (!mounted) return;
      await openChat(
        context,
        conversationId: c.id,
        title: c.name,
        avatarUrl: c.avatarUrl,
        isGroup: true,
      );
      if (mounted) _search(_input.text);
    } on ApiException catch (e) {
      if (mounted) _toast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final channels = _channels;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          key: const Key('channel_search_input'),
          controller: _input,
          onChanged: (q) {
            _debounce?.cancel();
            _debounce = Timer(
              const Duration(milliseconds: 300),
              () => _search(q),
            );
          },
          decoration: const InputDecoration(
            hintText: 'Find channels',
            border: InputBorder.none,
          ),
        ),
      ),
      body: channels == null
          ? const SkeletonList()
          : channels.isEmpty
          ? const EmptyState(
              icon: Icons.campaign_outlined,
              title: 'No channels found',
              message: 'Start one from the pencil button in your Inbox.',
            )
          : ListView(
              children: [
                for (final c in channels)
                  ListTile(
                    key: Key('channel_${c.id}'),
                    leading: Avatar(url: c.avatarUrl, name: c.name, size: 46),
                    title: Text(c.name),
                    subtitle: Text(
                      c.description?.isNotEmpty ?? false
                          ? c.description!
                          : '${c.subscriberCount} subscribers',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: c.joined
                        ? const Text(
                            'Joined',
                            style: TextStyle(color: FliqColors.muted),
                          )
                        : FilledButton(
                            key: Key('join_${c.id}'),
                            onPressed: () => _open(c),
                            child: const Text('Join'),
                          ),
                    onTap: () => _open(c),
                  ),
              ],
            ),
    );
  }
}
