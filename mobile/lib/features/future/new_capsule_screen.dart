import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/capsule.dart';
import '../../core/networking/api_client.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../inbox/chat_widgets.dart' show uploadFileFromPath;
import 'future_screen.dart' show formatDay;

/// Picks a photo or video to seal in a capsule (null = cancelled).
typedef PickCapsuleMedia = Future<UploadFile?> Function();

Future<UploadFile?> _pickFromGallery() async {
  final file = await ImagePicker().pickMedia();
  return file == null ? null : uploadFileFromPath(file.path);
}

/// Seals a new time capsule: what's inside, when it opens, who can see it.
class NewCapsuleScreen extends StatefulWidget {
  const NewCapsuleScreen({super.key, this.pickMedia = _pickFromGallery});
  final PickCapsuleMedia pickMedia;

  @override
  State<NewCapsuleScreen> createState() => _NewCapsuleScreenState();
}

class _NewCapsuleScreenState extends State<NewCapsuleScreen> {
  final _title = TextEditingController();
  final _note = TextEditingController();
  final _person = TextEditingController();
  final List<String> _people = [];
  UploadFile? _media;
  CapsuleAudience _audience = CapsuleAudience.self;
  late DateTime _unlockAt = _inMonths(12);
  String _preset = '1y';
  bool _sealing = false;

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

  Future<void> _attach() async {
    try {
      final file = await widget.pickMedia();
      if (file != null && mounted) setState(() => _media = file);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              "Couldn't open your photos. Check FLIQ can use them.",
            ),
          ),
        );
      }
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: _unlockAt,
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
    final name = _person.text.trim().replaceFirst('@', '');
    if (name.isEmpty || _people.contains(name) || _people.length >= 20) return;
    setState(() {
      _people.add(name);
      _person.clear();
    });
  }

  String? get _problem {
    if (_title.text.trim().isEmpty) return 'Give your capsule a name.';
    if (_note.text.trim().isEmpty && _media == null) {
      return 'Add a note, a photo or a video.';
    }
    if (_unlockAt.difference(DateTime.now()).inMinutes < 60) {
      return 'Pick a time at least 1 hour from now.';
    }
    if (_audience == CapsuleAudience.people && _people.isEmpty) {
      return 'Add at least one person.';
    }
    return null;
  }

  Future<void> _seal() async {
    final problem = _problem;
    if (problem != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(problem)));
      return;
    }
    setState(() => _sealing = true);
    final api = context.read<FliqApi>();
    try {
      String? url;
      String? type;
      if (_media != null) {
        (url, type) = await api.uploadCapsuleMedia(_media!);
      }
      final made = await api.createCapsule(
        title: _title.text.trim(),
        note: _note.text,
        mediaUrl: url,
        mediaType: type,
        audience: _audience,
        unlockAt: _unlockAt,
        recipients: _audience == CapsuleAudience.people ? _people : const [],
      );
      if (mounted) Navigator.of(context).pop(made);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _sealing = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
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
    final media = _media;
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
              decoration: const InputDecoration(
                labelText: 'Name',
                hintText: 'Open on my 30th birthday',
              ),
              onChanged: (_) => setState(() {}),
            ),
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
            const SizedBox(height: 4),
            OutlinedButton.icon(
              key: const Key('capsule_attach'),
              onPressed: _sealing ? null : _attach,
              icon: Icon(
                media == null
                    ? Icons.add_photo_alternate_outlined
                    : media.contentType.startsWith('video/')
                    ? Icons.videocam_rounded
                    : Icons.photo_rounded,
              ),
              label: Text(
                media == null
                    ? 'Add a photo or video'
                    : media.contentType.startsWith('video/')
                    ? 'Video added · change'
                    : 'Photo added · change',
              ),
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
            if (_audience == CapsuleAudience.people) ...[
              const SizedBox(height: 10),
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
                children: [
                  for (final p in _people)
                    InputChip(
                      label: Text('@$p'),
                      onDeleted: () => setState(() => _people.remove(p)),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 14),
            const Text(
              "Once sealed, nobody can open it before the date, not even you. "
              "Everyone you chose gets a notification when it opens.",
              style: TextStyle(color: Colors.white60, fontSize: 13),
            ),
            const SizedBox(height: 20),
            GradientButton(
              key: const Key('capsule_seal'),
              label: _sealing ? 'Sealing…' : 'Seal capsule',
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
