import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../../core/data/eventverse_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/event.dart';
import '../../core/models/video.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../feed/format.dart' show Avatar;
import 'event_interact_sheet.dart';

/// For the host and moderators: the numbers, who's going, polls and
/// questions, replays, and ending or cancelling.
class EventManageScreen extends StatefulWidget {
  const EventManageScreen({super.key, required this.view});

  final EventView view;

  @override
  State<EventManageScreen> createState() => _EventManageScreenState();
}

class _EventManageScreenState extends State<EventManageScreen> {
  late final FliqApi _api = context.read<FliqApi>();
  late EventView _view = widget.view;
  EventStats? _stats;
  List<EventPerson>? _people;
  String? _error;

  String get _code => _view.event.code;
  bool get _isOwner => _view.me.role == 'owner';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        _api.eventStats(_code),
        _api.eventPeople(_code),
        _api.event(_code),
      ]);
      if (!mounted) return;
      setState(() {
        _stats = results[0] as EventStats;
        _people = results[1] as List<EventPerson>;
        _view = results[2] as EventView;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _say(String t) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _setPerson(EventPerson p, String status) async {
    try {
      final list = await _api.setEventPerson(_code, p.user.username, status);
      if (mounted) setState(() => _people = list);
    } on ApiException catch (e) {
      if (mounted) _say(e.message);
    }
  }

  Future<void> _confirm(
    String title,
    String body,
    String yes,
    Future<EventView> Function() action,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Back'),
          ),
          FilledButton(
            key: const Key('event_confirm_yes'),
            onPressed: () => Navigator.pop(c, true),
            child: Text(yes),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final v = await action();
      if (mounted) setState(() => _view = v);
    } on ApiException catch (e) {
      if (mounted) _say(e.message);
    }
  }

  Future<void> _pickReplay(EventRoomInfo room) async {
    final username = context.read<AuthState>().user?.username;
    if (username == null) return;
    final videos = await _api.profileVideos(username);
    if (!mounted) return;
    final picked = await showModalBottomSheet<FliqVideo?>(
      context: context,
      backgroundColor: FliqColors.surface,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(c).size.height * 0.6,
          child: ListView(
            children: [
              const ListTile(
                title: Text('Pick the recording for this room'),
                subtitle: Text(
                  'Post the recording as a video first, then pick it here.',
                ),
              ),
              if (room.replayVideoId != null)
                ListTile(
                  key: const Key('replay_remove'),
                  leading: const Icon(Icons.close),
                  title: const Text('No replay'),
                  onTap: () => Navigator.pop(c, null),
                ),
              for (final v in videos)
                ListTile(
                  key: Key('replay_pick_${v.id}'),
                  leading: SizedBox(
                    width: 44,
                    child: Image.network(
                      v.thumbnailUrl ?? "",
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const Icon(Icons.movie),
                    ),
                  ),
                  title: Text(
                    v.caption.isEmpty ? 'Video' : v.caption,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: v.id == room.replayVideoId
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () => Navigator.pop(c, v),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (picked == null && room.replayVideoId == null) return;
    try {
      final v = await _api.setEventReplay(_code, room.id, picked?.id);
      if (mounted) setState(() => _view = v);
    } on ApiException catch (e) {
      if (mounted) _say(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = _view.event;
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        backgroundColor: FliqColors.background,
        appBar: AppBar(
          backgroundColor: FliqColors.background,
          title: Text(e.title, overflow: TextOverflow.ellipsis),
          bottom: const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: 'Numbers'),
              Tab(text: 'People'),
              Tab(text: 'Polls & Q&A'),
              Tab(text: 'Replays'),
            ],
          ),
        ),
        body: _error != null && _stats == null
            ? Center(child: Text(_error!))
            : TabBarView(
                children: [
                  _numbers(),
                  _peopleTab(),
                  EventInteractSheet(code: _code, inSheet: false),
                  _replays(),
                ],
              ),
      ),
    );
  }

  Widget _numbers() {
    final s = _stats;
    if (s == null) return const Center(child: CircularProgressIndicator());
    final e = _view.event;
    final t = s.tickets;
    final q = s.questions;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _Stat(
                'Going',
                '${s.n('registered')}${s.raw['capacity'] != null ? ' / ${s.raw['capacity']}' : ''}',
                key: const Key('stat_going'),
              ),
              _Stat('Came', '${s.n('attendees')}', key: const Key('stat_came')),
              _Stat(
                'Turnout',
                s.attendanceRate == null ? '–' : '${s.attendanceRate}%',
              ),
              _Stat('Watch time', '${s.n('watchMinutes')} min'),
              _Stat('Avg per person', '${s.n('avgMinutes')} min'),
              if (s.n('pending') > 0) _Stat('Waiting', '${s.n('pending')}'),
            ],
          ),
          const SizedBox(height: 18),
          const Text(
            'Rooms',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          for (final r in s.rooms)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('${r['name']}'),
              subtitle: Text(
                r['ranLive'] == true
                    ? 'Peak ${r['peakViewers']} · ${r['attendees']} people · ${r['watchMinutes']} min · '
                          '${r['chatMessages']} messages · ${r['giftCoins']} gift coins · ${r['replayViews']} replay views'
                    : "Hasn't been live yet",
              ),
            ),
          const SizedBox(height: 8),
          const Text(
            'Polls and questions',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          for (final p in s.polls)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text('${p['question']}'),
              trailing: Text('${p['votes']} votes'),
            ),
          Text(
            '${q['asked'] ?? 0} questions asked · ${q['answered'] ?? 0} answered · ${q['waiting'] ?? 0} waiting',
            style: const TextStyle(color: FliqColors.muted),
          ),
          if ((t['price'] as num? ?? 0) > 0) ...[
            const SizedBox(height: 18),
            const Text(
              'Tickets',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            Text(
              '${t['sold']} sold at ${t['price']} coins · ${t['refunded']} refunded\n'
              '${t['coins']} coins kept, ${t['diamonds']} diamonds for you · '
              '${t['paidOut'] == true ? 'paid to your wallet' : 'paid when the event ends'}',
              style: const TextStyle(color: FliqColors.muted, height: 1.4),
            ),
          ],
          if (_isOwner && !e.isOver) ...[
            const SizedBox(height: 28),
            if (e.status == 'live' || e.startsAt.isBefore(DateTime.now()))
              OutlinedButton(
                key: const Key('event_end_now'),
                onPressed: () => _confirm(
                  'End the event now?',
                  'Every room closes for everyone. Ticket money goes to your wallet as diamonds.',
                  'End event',
                  () => _api.endEvent(_code),
                ),
                child: const Text('End the event'),
              ),
            TextButton(
              key: const Key('event_cancel'),
              style: TextButton.styleFrom(foregroundColor: FliqColors.danger),
              onPressed: () => _confirm(
                'Cancel this event?',
                'Everyone going is told, and every ticket is refunded.',
                'Cancel event',
                () => _api.cancelEvent(_code),
              ),
              child: const Text('Cancel the event'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _peopleTab() {
    final people = _people;
    if (people == null) return const Center(child: CircularProgressIndicator());
    if (people.isEmpty) {
      return const Center(
        child: Text(
          'Nobody has registered yet.',
          style: TextStyle(color: FliqColors.muted),
        ),
      );
    }
    final order = {
      'pending': 0,
      'registered': 1,
      'declined': 2,
      'cancelled': 3,
      'removed': 4,
    };
    final sorted = [...people]
      ..sort((a, b) => (order[a.status] ?? 9).compareTo(order[b.status] ?? 9));
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        children: [
          for (final p in sorted)
            ListTile(
              key: Key('event_person_${p.user.username}'),
              leading: Avatar(
                url: p.user.avatarUrl,
                name: p.user.username,
                size: 36,
              ),
              title: Text('@${p.user.username}'),
              subtitle: Text(
                [
                  switch (p.status) {
                    'pending' => 'Waiting for you',
                    'registered' => 'Going',
                    'declined' => 'Declined',
                    'cancelled' => 'Gave up their place',
                    _ => 'Removed',
                  },
                  if (p.paidCoins > 0) '${p.paidCoins} coins',
                ].join(' · '),
              ),
              trailing: p.status == 'pending'
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          key: Key('approve_${p.user.username}'),
                          icon: const Icon(
                            Icons.check_circle_outline,
                            color: FliqColors.success,
                          ),
                          onPressed: () => _setPerson(p, 'registered'),
                        ),
                        IconButton(
                          key: Key('decline_${p.user.username}'),
                          icon: const Icon(Icons.cancel_outlined),
                          onPressed: () => _setPerson(p, 'declined'),
                        ),
                      ],
                    )
                  : p.status == 'registered'
                  ? TextButton(
                      key: Key('remove_${p.user.username}'),
                      onPressed: () => _setPerson(p, 'removed'),
                      child: const Text('Remove'),
                    )
                  : null,
            ),
        ],
      ),
    );
  }

  Widget _replays() {
    final e = _view.event;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(switch (e.replayAccess) {
          'everyone' => 'Replays: everyone can watch.',
          'off' => 'Replays are off for this event.',
          _ => 'Replays: only people who had a place, and your crew.',
        }, style: const TextStyle(color: FliqColors.muted)),
        const SizedBox(height: 6),
        const Text(
          'FLIQ shows each room\'s replay once the event has ended. Post the recording '
          'as a video, then pick it for its room.',
          style: TextStyle(color: FliqColors.muted, fontSize: 12),
        ),
        const SizedBox(height: 10),
        for (final r in e.rooms)
          ListTile(
            key: Key('replay_room_${r.id}'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.replay_circle_filled_outlined),
            title: Text(r.name),
            subtitle: Text(
              r.replayVideoId == null ? 'No replay yet' : 'Replay added',
            ),
            trailing: _isOwner && e.replayAccess != 'off'
                ? TextButton(
                    onPressed: () => _pickReplay(r),
                    child: Text(r.replayVideoId == null ? 'Add' : 'Change'),
                  )
                : null,
          ),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, {super.key});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Container(
    width: 150,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: FliqColors.surface2,
      borderRadius: BorderRadius.circular(FliqSizes.radius),
      border: Border.all(color: FliqColors.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
        Text(
          label,
          style: const TextStyle(color: FliqColors.muted, fontSize: 12),
        ),
      ],
    ),
  );
}
