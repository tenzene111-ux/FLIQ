import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/capsule.dart';
import '../../core/networking/api_client.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import 'capsule_media.dart';
import 'future_screen.dart' show formatDay;

/// Seals a new time capsule: what's inside, the occasion, when it opens,
/// who receives it and who may add to it.
class NewCapsuleScreen extends StatefulWidget {
  const NewCapsuleScreen({super.key, this.people = const {}});

  /// People to start with (e.g. from a chat's "Time capsule" option).
  final Map<String, CapsuleRole> people;

  @override
  State<NewCapsuleScreen> createState() => _NewCapsuleScreenState();
}

class _NewCapsuleScreenState extends State<NewCapsuleScreen> {
  static const _maxFiles = 10;

  final _title = TextEditingController();
  final _note = TextEditingController();
  final _person = TextEditingController();
  late final Map<String, CapsuleRole> _people = {...widget.people};
  final List<UploadFile> _files = [];
  CapsuleOccasion? _occasion;
  late CapsuleAudience _audience = widget.people.isEmpty
      ? CapsuleAudience.self
      : CapsuleAudience.people;
  late DateTime _unlockAt = _inMonths(12);
  String _preset = '1y';
  bool _sealing = false;
  String? _progress;

  static DateTime _inMonths(int months) {
    final n = DateTime.now();
    return DateTime(n.year, n.month + months, n.day, n.hour, n.minute);
  }

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    _person.dispose();
    super.dispose();
  }

  void _toast(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _addFile() async {
    if (_files.length >= _maxFiles) {
      _toast('You can add up to $_maxFiles files.');
      return;
    }
    final choice = await askCapsuleAddChoice(context, withNote: false);
    if (choice == null || !mounted) return;
    final file = await getCapsuleFile(context, choice);
    if (file != null && mounted) setState(() => _files.add(file));
  }

  void _pickOccasion(CapsuleOccasion o) {
    setState(() {
      _occasion = _occasion == o ? null : o;
      if (_occasion == CapsuleOccasion.newYear) {
        // Midnight on the next 1 January.
        _preset = 'pick';
        _unlockAt = DateTime(DateTime.now().year + 1);
      }
    });
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: _unlockAt.isAfter(now) ? _unlockAt : now,
      firstDate: now,
      lastDate: DateTime(now.year + 25),
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_unlockAt),
    );
    if (!mounted) return;
    setState(() {
      _preset = 'pick';
      _unlockAt = DateTime(
        day.year,
        day.month,
        day.day,
        time?.hour ?? 9,
        time?.minute ?? 0,
      );
    });
  }

  void _addPerson() {
    final name = _person.text.trim().replaceFirst('@', '').toLowerCase();
    if (name.isEmpty || _people.containsKey(name) || _people.length >= 20) {
      return;
    }
    setState(() {
      _people[name] = CapsuleRole.recipient;
      _person.clear();
    });
  }

  String? get _problem {
    if (_title.text.trim().isEmpty) return 'Give your capsule a name.';
    if (_note.text.trim().isEmpty && _files.isEmpty) {
      return 'Add a note, a photo, a video or audio.';
    }
    if (_unlockAt.difference(DateTime.now()).inMinutes < 60) {
      return 'Pick a time at least 1 hour from now.';
    }
    if (_audience == CapsuleAudience.people && _people.isEmpty) {
      return 'Add at least one person to send it to.';
    }
    return null;
  }

  Future<void> _seal() async {
    // A name typed in the box but not added yet still counts.
    if (_person.text.trim().isNotEmpty) _addPerson();
    final problem = _problem;
    if (problem != null) return _toast(problem);
    setState(() => _sealing = true);
    final api = context.read<FliqApi>();
    try {
      final items = <Map<String, String>>[
        if (_note.text.trim().isNotEmpty)
          {'kind': 'text', 'text': _note.text.trim()},
      ];
      for (var i = 0; i < _files.length; i++) {
        setState(() => _progress = 'Uploading ${i + 1} of ${_files.length}…');
        final (url, kind) = await api.uploadCapsuleMedia(_files[i]);
        items.add({'kind': kind, 'url': url});
      }
      setState(() => _progress = 'Sealing…');
      final made = await api.createCapsule(
        title: _title.text.trim(),
        occasion: _occasion,
        items: items,
        audience: _audience,
        unlockAt: _unlockAt,
        people: _people,
      );
      if (mounted) Navigator.of(context).pop(made);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _sealing = false;
        _progress = null;
      });
      _toast(e.message);
    }
  }

  Widget _section(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 20, 0, 8),
    child: Text(
      text,
      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('New time capsule')),
      // A short form: built all at once, so nothing is lost while scrolling.
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('capsule_title'),
              controller: _title,
              maxLength: 80,
              decoration: InputDecoration(
                labelText: 'Name',
                hintText: _occasion == CapsuleOccasion.birthday
                    ? 'Happy 30th birthday!'
                    : 'Open on my 30th birthday',
              ),
              onChanged: (_) => setState(() {}),
            ),
            _section('Occasion'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final o in CapsuleOccasion.values)
                  ChoiceChip(
                    key: Key('occasion_${o.wire}'),
                    label: Text('${o.emoji} ${o.label}'),
                    selected: _occasion == o,
                    onSelected: (_) => _pickOccasion(o),
                  ),
              ],
            ),
            _section('Inside'),
            TextField(
              key: const Key('capsule_note_field'),
              controller: _note,
              maxLength: 2000,
              minLines: 3,
              maxLines: 8,
              decoration: const InputDecoration(
                labelText: 'A note to the future',
                alignLabelWithHint: true,
              ),
            ),
            for (var i = 0; i < _files.length; i++)
              ListTile(
                key: Key('capsule_file_$i'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(capsuleKindIcon(capsuleKindOf(_files[i]))),
                title: Text(switch (capsuleKindOf(_files[i])) {
                  'video' => 'Video',
                  'audio' => 'Audio clip',
                  _ => 'Photo',
                }),
                subtitle: Text(
                  _files[i].name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  key: Key('capsule_file_remove_$i'),
                  tooltip: 'Remove',
                  onPressed: _sealing
                      ? null
                      : () => setState(() => _files.removeAt(i)),
                  icon: const Icon(Icons.close_rounded),
                ),
              ),
            const SizedBox(height: 4),
            OutlinedButton.icon(
              key: const Key('capsule_attach'),
              onPressed: _sealing ? null : _addFile,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add a photo, video or audio'),
            ),
            _section('Opens'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (key, label, months) in const [
                  ('1m', 'In 1 month', 1),
                  ('1y', 'In 1 year', 12),
                  ('5y', 'In 5 years', 60),
                ])
                  ChoiceChip(
                    key: Key('unlock_$key'),
                    label: Text(label),
                    selected: _preset == key,
                    onSelected: (_) => setState(() {
                      _preset = key;
                      _unlockAt = _inMonths(months);
                    }),
                  ),
                ChoiceChip(
                  key: const Key('unlock_pick'),
                  label: const Text('Pick a date'),
                  selected: _preset == 'pick',
                  onSelected: (_) => _pickDate(),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Opens ${formatDay(_unlockAt)}, in ${timeUntil(_unlockAt)}',
              key: const Key('capsule_opens_on'),
              style: const TextStyle(color: FliqColors.muted),
            ),
            _section('Who can open it'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final a in CapsuleAudience.values)
                  ChoiceChip(
                    key: Key('audience_${a.wire}'),
                    label: Text(a.label),
                    selected: _audience == a,
                    onSelected: (_) => setState(() => _audience = a),
                  ),
              ],
            ),
            _section('Invite people'),
            const Text(
              'Tap a name to switch between "Receives it" and "Can add to '
              'it". People who can add put in their own notes, photos and '
              'audio, sealed like yours.',
              style: TextStyle(color: FliqColors.muted, fontSize: 12.5),
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('capsule_person'),
                    controller: _person,
                    decoration: const InputDecoration(
                      hintText: 'Username',
                      prefixText: '@',
                    ),
                    onSubmitted: (_) => _addPerson(),
                  ),
                ),
                IconButton(
                  key: const Key('capsule_person_add'),
                  onPressed: _addPerson,
                  icon: const Icon(Icons.person_add_alt_1_rounded),
                ),
              ],
            ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final e in _people.entries)
                  InputChip(
                    key: Key('person_role_${e.key}'),
                    avatar: Icon(
                      e.value == CapsuleRole.contributor
                          ? Icons.edit_note_rounded
                          : Icons.card_giftcard_rounded,
                      size: 18,
                    ),
                    label: Text('@${e.key} · ${e.value.label}'),
                    onPressed: () => setState(
                      () => _people[e.key] = e.value == CapsuleRole.recipient
                          ? CapsuleRole.contributor
                          : CapsuleRole.recipient,
                    ),
                    onDeleted: () => setState(() => _people.remove(e.key)),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            const Text(
              'Once sealed, nobody can open it before the date, not even you. '
              "The people you invite are told it's coming, and get it in "
              'their notifications and chat when it opens. You can change '
              'the date and people, or cancel it, until then.',
              style: TextStyle(color: Colors.white60, fontSize: 13),
            ),
            const SizedBox(height: 20),
            GradientButton(
              key: const Key('capsule_seal'),
              label: _progress ?? 'Seal capsule',
              icon: Icons.lock_rounded,
              loading: _sealing,
              onPressed: _sealing ? null : _seal,
            ),
          ],
        ),
      ),
    );
  }
}
