import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../../core/auth/auth_state.dart';
import '../../core/data/eventverse_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/event.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/format.dart' show Avatar;
import '../inbox/chat_screen.dart';
import '../live/live_room_screen.dart';
import '../profile/profile_screen.dart';
import 'event_card.dart';
import 'event_editor_screen.dart';
import 'event_interact_sheet.dart';
import 'event_manage_screen.dart';

/// One event: when, who, its rooms, getting a place, and going in.
class EventScreen extends StatefulWidget {
  const EventScreen({super.key, required this.code, this.linkKey});

  final String code;

  /// The secret part of a link-only event's link.
  final String? linkKey;

  @override
  State<EventScreen> createState() => _EventScreenState();
}

class _EventScreenState extends State<EventScreen> {
  late final FliqApi _api = context.read<FliqApi>();
  EventView? _view;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final v = await _api.event(widget.code, key: widget.linkKey);
      if (mounted) {
        setState(() {
          _view = v;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load this event.");
    }
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _run(Future<EventView> Function() action) async {
    setState(() => _busy = true);
    try {
      final v = await action();
      if (!mounted) return;
      setState(() => _view = v);
      if (v.note != null) _say(v.note!);
    } on ApiException catch (e) {
      if (mounted) _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _register() async {
    final e = _view!.event;
    if (e.ticketCoins > 0) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Buy a ticket?'),
          content: Text(
            'A ticket costs ${e.ticketCoins} coins from your wallet. '
            "You can give it back for a refund until the event starts. "
            'The host is paid once the event ends.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Not now'),
            ),
            FilledButton(
              key: const Key('event_buy_yes'),
              onPressed: () => Navigator.pop(c, true),
              child: Text('Pay ${e.ticketCoins} coins'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    await _run(() => _api.registerForEvent(widget.code, key: widget.linkKey));
  }

  Future<void> _leave() async {
    final v = _view!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(
          v.me.registrationStatus == 'pending'
              ? 'Take back your request?'
              : 'Give up your place?',
        ),
        content: Text(
          v.me.paidCoins > 0
              ? (v.event.status == 'upcoming'
                    ? 'Your ${v.me.paidCoins} coins come back to your wallet.'
                    : "The event has started, so the ticket can't be refunded.")
              : 'You can register again later if there is room.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Keep it'),
          ),
          TextButton(
            key: const Key('event_leave_yes'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Give it up'),
          ),
        ],
      ),
    );
    if (ok == true) await _run(() => _api.leaveEvent(widget.code));
  }

  Future<void> _watch(EventRoomInfo room) async {
    final id = room.liveStreamId;
    if (id == null) return;
    try {
      final live = await _api.liveRoomById(id);
      if (!mounted) return;
      final me = context.read<AuthState>().user?.id;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              LiveRoomScreen(room: live, isHost: live.host.id == me),
        ),
      );
      _load();
    } on ApiException catch (e) {
      if (mounted) _say(e.message);
    }
  }

  Future<void> _start(EventRoomInfo room) async {
    setState(() => _busy = true);
    try {
      final live = await _api.startEventRoom(widget.code, room.id);
      if (!mounted) return;
      setState(() => _busy = false);
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => LiveRoomScreen(room: live, isHost: true),
        ),
      );
      _load();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _say(e.message);
      }
    }
  }

  Future<void> _replay(EventRoomInfo room) async {
    final r = room.replay;
    if (r == null) return;
    _api.eventReplayViewed(widget.code, room.id).ignore();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EventReplayScreen(
          title: '${_view!.event.title} · ${room.name}',
          replay: r,
        ),
      ),
    );
  }

  void _openChat() {
    final v = _view!;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChatScreen(
          conversationId: v.me.chatId!,
          title: v.event.title,
          isGroup: true,
        ),
      ),
    );
  }

  void _openInteract() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: FliqColors.surface,
      builder: (_) => EventInteractSheet(code: widget.code),
    );
  }

  Future<void> _share() async {
    final link = _view!.event.link;
    await Clipboard.setData(ClipboardData(text: link));
    if (!mounted) return;
    _say('Link copied. Paste it in a chat to invite people.');
    SharePlus.instance.share(ShareParams(text: link)).ignore();
  }

  @override
  Widget build(BuildContext context) {
    final v = _view;
    return Scaffold(
      backgroundColor: FliqColors.background,
      appBar: AppBar(
        backgroundColor: FliqColors.background,
        title: const Text('Event'),
        actions: [
          if (v != null)
            IconButton(
              key: const Key('event_share'),
              tooltip: 'Share',
              icon: const Icon(Icons.ios_share_rounded),
              onPressed: _share,
            ),
          if (v != null && v.me.canManage)
            IconButton(
              key: const Key('event_manage'),
              tooltip: 'Manage',
              icon: const Icon(Icons.tune_rounded),
              onPressed: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => EventManageScreen(view: v),
                  ),
                );
                _load();
              },
            ),
        ],
      ),
      body: v == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(_error!, textAlign: TextAlign.center),
                    ),
            )
          : RefreshIndicator(onRefresh: _load, child: _body(v)),
    );
  }

  Widget _body(EventView v) {
    final e = v.event;
    final me = v.me;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
      children: [
        Row(
          children: [
            EventStatusChip(status: e.status),
            const SizedBox(width: 8),
            Text(e.category, style: const TextStyle(color: FliqColors.muted)),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          e.title,
          key: const Key('event_title'),
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        _InfoLine(
          icon: Icons.schedule_rounded,
          text: e.endsAt == null
              ? eventWhen(e.startsAt)
              : '${eventWhen(e.startsAt)} – ${eventWhen(e.endsAt!)}',
        ),
        _InfoLine(
          icon: Icons.confirmation_number_outlined,
          text: [
            eventPrice(e.ticketCoins),
            switch (e.registration) {
              'none' => 'no sign-up needed',
              'approval' => 'host approves places',
              _ => 'register to watch',
            },
            if (e.spotsLeft != null) '${e.spotsLeft} places left',
          ].join(' · '),
        ),
        _InfoLine(
          icon: Icons.people_alt_outlined,
          text: '${e.registered} going',
        ),
        const SizedBox(height: 8),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Avatar(
            url: e.owner.avatarUrl,
            name: e.owner.username,
            size: 40,
          ),
          title: Text(e.owner.displayName),
          subtitle: Text('Host · @${e.owner.username}'),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => ProfileScreen(username: e.owner.username),
            ),
          ),
        ),
        if (e.description?.isNotEmpty == true) ...[
          Text(e.description!, style: const TextStyle(height: 1.4)),
          const SizedBox(height: 12),
        ],
        if (me.crewInviteRole != null) _crewInvite(me.crewInviteRole!),
        _action(v),
        const SizedBox(height: 18),
        Text(
          e.rooms.length == 1 ? 'Room' : 'Rooms',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        for (final r in e.rooms) _room(v, r),
        if (e.crew.isNotEmpty) ...[
          const SizedBox(height: 14),
          const Text(
            'Running it',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          for (final c in e.crew)
            if (c.user != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: Avatar(
                  url: c.user!.avatarUrl,
                  name: c.user!.username,
                  size: 32,
                ),
                title: Text('@${c.user!.username}'),
                subtitle: Text(
                  [
                    switch (c.role) {
                      'camera' =>
                        'Camera${c.label != null ? ' · ${c.label}' : ''}',
                      'speaker' => 'Speaker',
                      _ => 'Moderator',
                    },
                    if (c.roomId != null)
                      e.rooms
                              .where((r) => r.id == c.roomId)
                              .map((r) => r.name)
                              .firstOrNull ??
                          '',
                    if (c.status != null && c.status != 'accepted')
                      c.status == 'invited' ? 'asked' : 'said no',
                  ].where((s) => s.isNotEmpty).join(' · '),
                ),
              ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (me.canWatch && !e.isOver)
              OutlinedButton.icon(
                key: const Key('event_interact'),
                onPressed: _openInteract,
                icon: const Icon(Icons.how_to_vote_outlined),
                label: const Text('Polls & questions'),
              ),
            if (me.chatId != null)
              OutlinedButton.icon(
                key: const Key('event_chat'),
                onPressed: _openChat,
                icon: const Icon(Icons.forum_outlined),
                label: const Text('Event chat'),
              ),
            if (me.role == 'owner' && !e.isOver)
              OutlinedButton.icon(
                key: const Key('event_edit'),
                onPressed: () async {
                  final code = await Navigator.of(context).push<String>(
                    MaterialPageRoute(
                      builder: (_) => EventEditorScreen(existing: v),
                    ),
                  );
                  if (code != null) _load();
                },
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Edit'),
              ),
          ],
        ),
      ],
    );
  }

  Widget _crewInvite(String role) {
    final what = switch (role) {
      'camera' => 'run a camera',
      'speaker' => 'speak',
      _ => 'moderate',
    };
    return Container(
      key: const Key('event_crew_invite'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: FliqColors.surface2,
        borderRadius: BorderRadius.circular(FliqSizes.radiusLg),
        border: Border.all(color: FliqColors.purple.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text("You've been asked to $what at this event."),
          const SizedBox(height: 10),
          Row(
            children: [
              FilledButton(
                key: const Key('event_crew_yes'),
                onPressed: _busy
                    ? null
                    : () => _run(
                        () => _api.answerEventCrew(widget.code, accept: true),
                      ),
                child: const Text("I'll help"),
              ),
              const SizedBox(width: 8),
              TextButton(
                key: const Key('event_crew_no'),
                onPressed: _busy
                    ? null
                    : () => _run(
                        () => _api.answerEventCrew(widget.code, accept: false),
                      ),
                child: const Text("I can't"),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _action(EventView v) {
    final e = v.event;
    final me = v.me;
    if (e.status == 'cancelled') {
      return const _Notice(text: 'This event was cancelled.');
    }
    if (me.role != null) {
      return _Notice(
        text: me.role == 'owner'
            ? "You're hosting. Open a room when it's time."
            : "You're helping run this event.",
      );
    }
    final status = me.registrationStatus;
    if (status == 'registered') {
      return Row(
        children: [
          const Expanded(child: _Notice(text: "You're going.", good: true)),
          if (!e.isOver)
            TextButton(
              key: const Key('event_leave'),
              onPressed: _busy ? null : _leave,
              child: const Text('Give up place'),
            ),
        ],
      );
    }
    if (status == 'pending') {
      return Row(
        children: [
          const Expanded(
            child: _Notice(text: 'Waiting for the host to approve you.'),
          ),
          TextButton(
            key: const Key('event_leave'),
            onPressed: _busy ? null : _leave,
            child: const Text('Take back'),
          ),
        ],
      );
    }
    if (status == 'removed' || status == 'declined') {
      return _Notice(
        text: status == 'removed'
            ? 'The host removed you from this event.'
            : "The host didn't approve your place.",
      );
    }
    if (e.isOver) return const _Notice(text: 'This event has ended.');
    if (e.registration == 'none' && me.canWatch) {
      return const _Notice(text: 'No sign-up needed. Join any live room.');
    }
    if (e.spotsLeft == 0) return const _Notice(text: 'This event is full.');
    return GradientButton(
      key: const Key('event_register'),
      loading: _busy,
      label: e.ticketCoins > 0
          ? 'Get a ticket · ${e.ticketCoins} coins'
          : e.registration == 'approval'
          ? 'Ask for a place'
          : 'Register',
      onPressed: _register,
    );
  }

  Widget _room(EventView v, EventRoomInfo r) {
    final e = v.event;
    Widget? trailing;
    if (r.live && r.liveStreamId != null) {
      trailing = FilledButton(
        key: Key('event_watch_${r.id}'),
        style: FilledButton.styleFrom(backgroundColor: FliqColors.danger),
        onPressed: () => v.me.canWatch
            ? _watch(r)
            : _say(v.me.watchReason ?? 'Register to watch this room.'),
        child: const Text('Watch'),
      );
    } else if (r.canStart && !r.live && !e.isOver) {
      trailing = FilledButton(
        key: Key('event_start_${r.id}'),
        onPressed: _busy ? null : () => _start(r),
        child: const Text('Open room'),
      );
    } else if (r.replay != null) {
      trailing = OutlinedButton(
        key: Key('event_replay_${r.id}'),
        onPressed: () => _replay(r),
        child: const Text('Replay'),
      );
    }
    return Card(
      color: FliqColors.surface2,
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        key: Key('event_room_${r.id}'),
        leading: Icon(
          r.kind == 'audio' ? Icons.mic_none_rounded : Icons.videocam_outlined,
          color: r.live ? FliqColors.danger : FliqColors.muted,
        ),
        title: Text(r.name),
        subtitle: Text(
          [
            if (r.host != null) 'Host @${r.host!.username}',
            if (r.live) 'LIVE · ${r.viewerCount} watching',
            if (!r.live && e.status == 'live') 'Not open yet',
          ].join(' · '),
        ),
        trailing: trailing,
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Icon(icon, size: 18, color: FliqColors.muted),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: const TextStyle(color: FliqColors.muted)),
        ),
      ],
    ),
  );
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, this.good = false});
  final String text;
  final bool good;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: (good ? FliqColors.success : FliqColors.purple).withValues(
        alpha: 0.12,
      ),
      borderRadius: BorderRadius.circular(FliqSizes.radius),
    ),
    child: Text(text),
  );
}

/// Plays a room's replay video.
class EventReplayScreen extends StatefulWidget {
  const EventReplayScreen({
    super.key,
    required this.title,
    required this.replay,
  });

  final String title;
  final EventReplay replay;

  @override
  State<EventReplayScreen> createState() => _EventReplayScreenState();
}

class _EventReplayScreenState extends State<EventReplayScreen> {
  late final VideoPlayerController _c = VideoPlayerController.networkUrl(
    Uri.parse(widget.replay.playbackUrl),
  );
  bool _ready = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _c
        .initialize()
        .then((_) {
          if (!mounted) return;
          setState(() => _ready = true);
          _c.play();
        })
        .catchError((Object _) {
          if (mounted) setState(() => _error = "This replay won't play.");
        });
    _c.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, title: Text(widget.title)),
      body: Center(
        child: _error != null
            ? Text(_error!)
            : !_ready
            ? const CircularProgressIndicator()
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AspectRatio(
                    aspectRatio: _c.value.aspectRatio,
                    child: GestureDetector(
                      onTap: () => _c.value.isPlaying ? _c.pause() : _c.play(),
                      child: VideoPlayer(_c),
                    ),
                  ),
                  VideoProgressIndicator(_c, allowScrubbing: true),
                ],
              ),
      ),
    );
  }
}
