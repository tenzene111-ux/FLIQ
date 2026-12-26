import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/eventverse_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/event.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import 'event_card.dart';

const eventCategories = [
  'Music',
  'Talk',
  'Gaming',
  'Education',
  'Sports',
  'Comedy',
  'Business',
  'Community',
  'Other',
];

class _RoomDraft {
  _RoomDraft({this.id, String name = '', this.kind = 'video', String host = ''})
    : name = TextEditingController(text: name),
      host = TextEditingController(text: host);
  final String? id;
  final TextEditingController name;
  final TextEditingController host;
  String kind;
}

class _CrewDraft {
  _CrewDraft({
    String username = '',
    this.role = 'moderator',
    this.room,
    String label = '',
  }) : username = TextEditingController(text: username),
       label = TextEditingController(text: label);
  final TextEditingController username;
  final TextEditingController label;
  String role;
  int? room;
}

/// Makes or changes an event: when, who may come, tickets, rooms and crew.
/// Pops with the event's code once saved.
class EventEditorScreen extends StatefulWidget {
  const EventEditorScreen({super.key, this.existing});

  final EventView? existing;

  @override
  State<EventEditorScreen> createState() => _EventEditorScreenState();
}

class _EventEditorScreenState extends State<EventEditorScreen> {
  late final FliqApi _api = context.read<FliqApi>();
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _invited = TextEditingController();
  final _capacity = TextEditingController();
  final _price = TextEditingController(text: '0');
  String _category = 'Other';
  late DateTime _start;
  DateTime? _end;
  String _visibility = 'public';
  String _registration = 'open';
  bool _audienceSpeak = true;
  bool _questionsReview = false;
  String _replay = 'attendees';
  bool _chat = true;
  final List<_RoomDraft> _rooms = [];
  final List<_CrewDraft> _crew = [];
  bool _saving = false;
  String? _error;

  bool get _editing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now().add(const Duration(days: 1));
    _start = DateTime(now.year, now.month, now.day, 19);
    final v = widget.existing;
    if (v == null) {
      _rooms.add(_RoomDraft(name: 'Main stage'));
      return;
    }
    final e = v.event;
    _title.text = e.title;
    _description.text = e.description ?? '';
    _category = eventCategories.contains(e.category) ? e.category : 'Other';
    _start = e.startsAt;
    _end = e.endsAt;
    _visibility = e.visibility;
    _registration = e.registration;
    _capacity.text = e.capacity?.toString() ?? '';
    _price.text = '${e.ticketCoins}';
    _audienceSpeak = e.audienceSpeak;
    _questionsReview = e.questionsReview;
    _replay = e.replayAccess;
    _chat = e.hasChat;
    for (final r in e.rooms) {
      _rooms.add(
        _RoomDraft(
          id: r.id,
          name: r.name,
          kind: r.kind,
          host: r.host != null && r.host!.id != e.owner.id
              ? r.host!.username
              : '',
        ),
      );
    }
    for (final c in e.crew) {
      if (c.user == null) continue;
      final room = e.rooms.indexWhere((r) => r.id == c.roomId);
      _crew.add(
        _CrewDraft(
          username: c.user!.username,
          role: c.role,
          room: room < 0 ? null : room,
          label: c.label ?? '',
        ),
      );
    }
  }

  @override
  void dispose() {
    for (final c in [_title, _description, _invited, _capacity, _price]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<DateTime?> _pick(DateTime from) async {
    final date = await showDatePicker(
      context: context,
      initialDate: from,
      firstDate: DateTime.now().subtract(const Duration(days: 1)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return null;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(from),
    );
    if (time == null) return null;
    return DateTime(date.year, date.month, date.day, time.hour, time.minute);
  }

  Map<String, Object?> _body() {
    final price = int.tryParse(_price.text.trim()) ?? 0;
    final capacity = int.tryParse(_capacity.text.trim());
    return {
      'title': _title.text.trim(),
      'description': _description.text.trim().isEmpty
          ? null
          : _description.text.trim(),
      'category': _category,
      'startsAt': _start.toUtc().toIso8601String(),
      'endsAt': _end?.toUtc().toIso8601String(),
      'visibility': _visibility,
      'invited': _visibility == 'invite'
          ? _invited.text
                .split(RegExp(r'[\s,]+'))
                .map((s) => s.replaceFirst('@', '').trim())
                .where((s) => s.isNotEmpty)
                .toList()
          : <String>[],
      'registration': price > 0 ? 'open' : _registration,
      'capacity': capacity != null && capacity > 0 ? capacity : null,
      'ticketCoins': price,
      'audienceSpeak': _audienceSpeak,
      'questionsReview': _questionsReview,
      'replayAccess': _replay,
      'chat': _chat,
      'rooms': [
        for (final r in _rooms)
          {
            if (r.id != null) 'id': r.id,
            'name': r.name.text.trim(),
            'kind': r.kind,
            if (r.host.text.trim().isNotEmpty)
              'host': r.host.text.trim().replaceFirst('@', ''),
          },
      ],
      'crew': [
        for (final c in _crew)
          if (c.username.text.trim().isNotEmpty)
            {
              'username': c.username.text.trim().replaceFirst('@', ''),
              'role': c.role,
              if (c.role != 'moderator') 'room': c.room ?? 0,
              if (c.role == 'camera' && c.label.text.trim().isNotEmpty)
                'label': c.label.text.trim(),
            },
      ],
    };
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) {
      setState(() => _error = 'Give your event a name.');
      return;
    }
    if (_rooms.any((r) => r.name.text.trim().isEmpty)) {
      setState(() => _error = 'Give each room a name.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final v = _editing
          ? await _api.updateEvent(widget.existing!.event.code, _body())
          : await _api.createEvent(_body());
      if (mounted) Navigator.pop(context, v.event.code);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final paid = (int.tryParse(_price.text.trim()) ?? 0) > 0;
    return Scaffold(
      backgroundColor: FliqColors.background,
      appBar: AppBar(
        backgroundColor: FliqColors.background,
        title: Text(_editing ? 'Edit event' : 'Host an event'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: [
          TextField(
            key: const Key('event_title_field'),
            controller: _title,
            maxLength: 80,
            decoration: const InputDecoration(labelText: 'Event name'),
          ),
          TextField(
            key: const Key('event_description_field'),
            controller: _description,
            maxLength: 1000,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'What happens (optional)',
            ),
          ),
          DropdownButtonFormField<String>(
            key: const Key('event_category'),
            initialValue: _category,
            decoration: const InputDecoration(labelText: 'Category'),
            items: [
              for (final c in eventCategories)
                DropdownMenuItem(value: c, child: Text(c)),
            ],
            onChanged: (v) => setState(() => _category = v ?? 'Other'),
          ),
          const SizedBox(height: 8),
          ListTile(
            key: const Key('event_start'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.schedule_rounded),
            title: const Text('Starts'),
            subtitle: Text(eventWhen(_start)),
            trailing: const Icon(Icons.edit_calendar_outlined),
            onTap: () async {
              final d = await _pick(_start);
              if (d != null) setState(() => _start = d);
            },
          ),
          ListTile(
            key: const Key('event_end'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.timer_off_outlined),
            title: const Text('Ends (optional)'),
            subtitle: Text(_end == null ? 'When you end it' : eventWhen(_end!)),
            trailing: _end == null
                ? const Icon(Icons.edit_calendar_outlined)
                : IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() => _end = null),
                  ),
            onTap: () async {
              final d = await _pick(
                _end ?? _start.add(const Duration(hours: 2)),
              );
              if (d != null) setState(() => _end = d);
            },
          ),
          const _Heading('Who can come'),
          _Choices(
            keyPrefix: 'vis',
            value: _visibility,
            options: const {
              'public': 'Everyone',
              'followers': 'My followers',
              'invite': 'Only people I invite',
              'link': 'Anyone with the secret link',
            },
            onChanged: (v) => setState(() => _visibility = v),
          ),
          if (_visibility == 'invite')
            TextField(
              key: const Key('event_invited'),
              controller: _invited,
              decoration: const InputDecoration(
                labelText: 'Usernames to invite',
                hintText: 'noah_wilson, ava_miller',
              ),
            ),
          const _Heading('Places'),
          if (!paid)
            _Choices(
              keyPrefix: 'reg',
              value: _registration,
              options: const {
                'open': 'Register to watch',
                'approval': 'I approve each place',
                'none': 'No sign-up, anyone can watch',
              },
              onChanged: (v) => setState(() => _registration = v),
            ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('event_capacity'),
                  controller: _capacity,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Most people (optional)',
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  key: const Key('event_price'),
                  controller: _price,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Ticket (coins, 0 = free)',
                  ),
                ),
              ),
            ],
          ),
          if (paid)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'Tickets are paid in FLIQ coins. People can give a ticket back '
                'for a refund until the event starts. You receive half of each '
                'ticket as diamonds once the event ends, the same as gifts.',
                style: TextStyle(color: FliqColors.muted, fontSize: 12),
              ),
            ),
          const _Heading('During the event'),
          SwitchListTile(
            key: const Key('event_audience_speak'),
            contentPadding: EdgeInsets.zero,
            value: _audienceSpeak,
            title: const Text('The audience can ask to come on stage'),
            onChanged: (v) => setState(() => _audienceSpeak = v),
          ),
          SwitchListTile(
            key: const Key('event_questions_review'),
            contentPadding: EdgeInsets.zero,
            value: _questionsReview,
            title: const Text('Check questions before they show'),
            onChanged: (v) => setState(() => _questionsReview = v),
          ),
          SwitchListTile(
            key: const Key('event_chat_switch'),
            contentPadding: EdgeInsets.zero,
            value: _chat,
            title: const Text('Group chat for everyone going'),
            onChanged: _editing && widget.existing!.event.hasChat
                ? null
                : (v) => setState(() => _chat = v),
          ),
          const Text('Replays', style: TextStyle(color: FliqColors.muted)),
          _Choices(
            keyPrefix: 'replay',
            value: _replay,
            options: const {
              'attendees': 'People who had a place',
              'everyone': 'Everyone',
              'off': 'No replays',
            },
            onChanged: (v) => setState(() => _replay = v),
          ),
          const _Heading('Rooms'),
          for (var i = 0; i < _rooms.length; i++) _roomEditor(i),
          if (_rooms.length < 6)
            TextButton.icon(
              key: const Key('event_add_room'),
              onPressed: () => setState(
                () => _rooms.add(_RoomDraft(name: 'Room ${_rooms.length + 1}')),
              ),
              icon: const Icon(Icons.add),
              label: const Text('Add a room'),
            ),
          const _Heading('Crew'),
          const Text(
            'Moderators help with chat, polls, questions and places. Speakers '
            'and cameras join a room on stage; each camera is an angle viewers '
            'can switch to. Everyone is asked first.',
            style: TextStyle(color: FliqColors.muted, fontSize: 12),
          ),
          for (var i = 0; i < _crew.length; i++) _crewEditor(i),
          if (_crew.length < 20)
            TextButton.icon(
              key: const Key('event_add_crew'),
              onPressed: () => setState(() => _crew.add(_CrewDraft())),
              icon: const Icon(Icons.person_add_alt),
              label: const Text('Add someone'),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                _error!,
                key: const Key('event_error'),
                style: const TextStyle(color: FliqColors.danger),
              ),
            ),
          const SizedBox(height: 12),
          GradientButton(
            key: const Key('event_save'),
            loading: _saving,
            label: _editing ? 'Save changes' : 'Create event',
            onPressed: _save,
          ),
        ],
      ),
    );
  }

  Widget _roomEditor(int i) {
    final r = _rooms[i];
    return Card(
      color: FliqColors.surface2,
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: Key('event_room_name_$i'),
                    controller: r.name,
                    maxLength: 40,
                    decoration: const InputDecoration(
                      labelText: 'Room name',
                      counterText: '',
                    ),
                  ),
                ),
                if (_rooms.length > 1)
                  IconButton(
                    key: Key('event_room_remove_$i'),
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => setState(() {
                      _rooms.removeAt(i);
                      for (final c in _crew) {
                        if (c.room == null) continue;
                        if (c.room == i) c.room = 0;
                        if (c.room! > i) c.room = c.room! - 1;
                      }
                    }),
                  ),
              ],
            ),
            Row(
              children: [
                SegmentedButton<String>(
                  key: Key('event_room_kind_$i'),
                  segments: const [
                    ButtonSegment(value: 'video', label: Text('Video')),
                    ButtonSegment(value: 'audio', label: Text('Audio')),
                  ],
                  selected: {r.kind},
                  onSelectionChanged: r.id != null
                      ? null
                      : (s) => setState(() => r.kind = s.first),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    key: Key('event_room_host_$i'),
                    controller: r.host,
                    decoration: const InputDecoration(
                      labelText: 'Host (blank = you)',
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _crewEditor(int i) {
    final c = _crew[i];
    return Card(
      color: FliqColors.surface2,
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: Key('event_crew_name_$i'),
                    controller: c.username,
                    decoration: const InputDecoration(labelText: 'Username'),
                  ),
                ),
                IconButton(
                  key: Key('event_crew_remove_$i'),
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => setState(() => _crew.removeAt(i)),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    key: Key('event_crew_role_$i'),
                    initialValue: c.role,
                    decoration: const InputDecoration(labelText: 'Job'),
                    items: const [
                      DropdownMenuItem(
                        value: 'moderator',
                        child: Text('Moderator'),
                      ),
                      DropdownMenuItem(
                        value: 'speaker',
                        child: Text('Speaker'),
                      ),
                      DropdownMenuItem(value: 'camera', child: Text('Camera')),
                    ],
                    onChanged: (v) => setState(() {
                      c.role = v ?? 'moderator';
                      c.room ??= 0;
                    }),
                  ),
                ),
                if (c.role != 'moderator') ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      key: Key('event_crew_room_$i'),
                      initialValue: (c.room ?? 0).clamp(0, _rooms.length - 1),
                      decoration: const InputDecoration(labelText: 'Room'),
                      items: [
                        for (var r = 0; r < _rooms.length; r++)
                          DropdownMenuItem(
                            value: r,
                            child: Text(
                              _rooms[r].name.text.isEmpty
                                  ? 'Room ${r + 1}'
                                  : _rooms[r].name.text,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) => setState(() => c.room = v),
                    ),
                  ),
                ],
              ],
            ),
            if (c.role == 'camera')
              TextField(
                key: Key('event_crew_label_$i'),
                controller: c.label,
                maxLength: 30,
                decoration: const InputDecoration(
                  labelText: 'Camera angle name',
                  hintText: 'Wide, Close-up, Crowd…',
                  counterText: '',
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 6),
    child: Text(
      text,
      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
    ),
  );
}

class _Choices extends StatelessWidget {
  const _Choices({
    required this.keyPrefix,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String keyPrefix;
  final String value;
  final Map<String, String> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => RadioGroup<String>(
    groupValue: value,
    onChanged: (v) {
      if (v != null) onChanged(v);
    },
    child: Column(
      children: [
        for (final o in options.entries)
          RadioListTile<String>(
            key: Key('${keyPrefix}_${o.key}'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: o.key,
            title: Text(o.value),
          ),
      ],
    ),
  );
}
