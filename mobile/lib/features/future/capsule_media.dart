import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/networking/api_client.dart';
import '../../core/ui/fliq_theme.dart';
import '../create/voice.dart';
import '../inbox/chat_widgets.dart' show chatTempPath, uploadFileFromPath;

/// Where a capsule's photos, videos and audio files come from. The phone's
/// gallery and files by default; tests provide fakes through Provider.
class CapsuleMediaSources {
  const CapsuleMediaSources({
    required this.pickPhotoOrVideo,
    required this.pickAudioFile,
  });

  final Future<UploadFile?> Function() pickPhotoOrVideo;
  final Future<UploadFile?> Function() pickAudioFile;

  static final phone = CapsuleMediaSources(
    pickPhotoOrVideo: () async {
      final file = await ImagePicker().pickMedia(
        imageQuality: 90,
        maxWidth: 2560,
      );
      return file == null ? null : uploadFileFromPath(file.path);
    },
    pickAudioFile: () async {
      final files = await FilePicker.pickFiles(type: FileType.audio);
      if (files.isEmpty) return null;
      final file = files.first;
      var path = file.path;
      if (path == null) {
        // Android can hand back a content:// file: copy it first.
        final ext = file.name.contains('.') ? file.name.split('.').last : 'm4a';
        path = await chatTempPath(
          'capsule-${DateTime.now().millisecondsSinceEpoch}.$ext',
        );
        await File(path).writeAsBytes(await file.readAsBytes());
      }
      return uploadFileFromPath(path);
    },
  );
}

CapsuleMediaSources capsuleMediaOf(BuildContext context) {
  try {
    return Provider.of<CapsuleMediaSources>(context, listen: false);
  } on ProviderNotFoundException {
    return CapsuleMediaSources.phone;
  }
}

/// The kind a file will be stored as in a capsule.
String capsuleKindOf(UploadFile f) => f.contentType.startsWith('video/')
    ? 'video'
    : f.contentType.startsWith('audio/')
    ? 'audio'
    : 'image';

IconData capsuleKindIcon(String kind) => switch (kind) {
  'video' => Icons.videocam_rounded,
  'audio' => Icons.graphic_eq_rounded,
  'image' => Icons.photo_rounded,
  _ => Icons.notes_rounded,
};

/// What to add: a note, a photo or video, a recording, or an audio file.
enum CapsuleAddChoice { note, media, record, audioFile }

/// Asks what to add to a capsule.
Future<CapsuleAddChoice?> askCapsuleAddChoice(
  BuildContext context, {
  bool withNote = true,
}) {
  return showModalBottomSheet<CapsuleAddChoice>(
    context: context,
    backgroundColor: FliqColors.surface2,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (withNote)
            ListTile(
              key: const Key('add_note'),
              leading: const Icon(Icons.notes_rounded),
              title: const Text('A note'),
              onTap: () => Navigator.pop(sheet, CapsuleAddChoice.note),
            ),
          ListTile(
            key: const Key('add_media'),
            leading: const Icon(Icons.add_photo_alternate_outlined),
            title: const Text('A photo or video'),
            onTap: () => Navigator.pop(sheet, CapsuleAddChoice.media),
          ),
          ListTile(
            key: const Key('add_record'),
            leading: const Icon(Icons.mic_rounded),
            title: const Text('Record your voice'),
            onTap: () => Navigator.pop(sheet, CapsuleAddChoice.record),
          ),
          ListTile(
            key: const Key('add_audio_file'),
            leading: const Icon(Icons.library_music_outlined),
            title: const Text('An audio file'),
            onTap: () => Navigator.pop(sheet, CapsuleAddChoice.audioFile),
          ),
        ],
      ),
    ),
  );
}

/// Gets a file for [choice] (not a note): picks it, or records it.
Future<UploadFile?> getCapsuleFile(
  BuildContext context,
  CapsuleAddChoice choice,
) async {
  final sources = capsuleMediaOf(context);
  if (choice == CapsuleAddChoice.record) return recordCapsuleAudio(context);
  try {
    return switch (choice) {
      CapsuleAddChoice.media => await sources.pickPhotoOrVideo(),
      CapsuleAddChoice.audioFile => await sources.pickAudioFile(),
      _ => null,
    };
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Couldn't open that. Check FLIQ is allowed to use it."),
        ),
      );
    }
    return null;
  }
}

/// Asks for a note's text.
Future<String?> askCapsuleNote(BuildContext context) async {
  final text = await showDialog<String>(
    context: context,
    builder: (_) => const _NoteDialog(),
  );
  return text == null || text.isEmpty ? null : text;
}

class _NoteDialog extends StatefulWidget {
  const _NoteDialog();

  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add a note'),
    content: TextField(
      key: const Key('add_note_field'),
      controller: _controller,
      autofocus: true,
      maxLength: 2000,
      minLines: 3,
      maxLines: 8,
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(
        key: const Key('add_note_ok'),
        onPressed: () => Navigator.pop(context, _controller.text.trim()),
        child: const Text('Add'),
      ),
    ],
  );
}

/// Records a voice clip in a sheet: tap to start, tap to stop, then keep it.
Future<UploadFile?> recordCapsuleAudio(BuildContext context) async {
  final path = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: FliqColors.surface2,
    isDismissible: false,
    builder: (_) => const _RecordSheet(),
  );
  if (path == null) return null;
  return uploadFileFromPath(path);
}

class _RecordSheet extends StatefulWidget {
  const _RecordSheet();

  @override
  State<_RecordSheet> createState() => _RecordSheetState();
}

class _RecordSheetState extends State<_RecordSheet> {
  VoiceRecorder? _recorder;
  DateTime? _since;
  Timer? _tick;
  String? _done;
  String? _problem;

  @override
  void dispose() {
    _tick?.cancel();
    _recorder?.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final recorder = voiceRecorderOf(context);
    final path = await chatTempPath(
      'capsule-voice-${DateTime.now().millisecondsSinceEpoch}.m4a',
    );
    final ok = await recorder.start(path);
    if (!mounted) return;
    if (!ok) {
      await recorder.dispose();
      setState(
        () =>
            _problem = 'Allow the microphone in your phone settings to record.',
      );
      return;
    }
    setState(() {
      _recorder = recorder;
      _since = DateTime.now();
      _done = null;
    });
    _tick = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => mounted ? setState(() {}) : null,
    );
  }

  Future<void> _stop() async {
    final recorder = _recorder;
    if (recorder == null) return;
    _tick?.cancel();
    final path = await recorder.stop();
    await recorder.dispose();
    if (!mounted) return;
    setState(() {
      _recorder = null;
      _done = path;
    });
  }

  @override
  Widget build(BuildContext context) {
    final recording = _recorder != null;
    final secs = _since == null
        ? 0
        : DateTime.now().difference(_since!).inSeconds;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              recording
                  ? 'Recording… ${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}'
                  : _done != null
                  ? 'Recorded'
                  : 'Record your voice',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
            ),
            if (_problem != null) ...[
              const SizedBox(height: 8),
              Text(_problem!, style: const TextStyle(color: Colors.redAccent)),
            ],
            const SizedBox(height: 16),
            GestureDetector(
              key: const Key('record_toggle'),
              onTap: recording ? _stop : _start,
              child: Container(
                width: 76,
                height: 76,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: recording ? null : FliqColors.brandGradient,
                  color: recording ? Colors.redAccent : null,
                ),
                child: Icon(
                  recording ? Icons.stop_rounded : Icons.mic_rounded,
                  color: Colors.white,
                  size: 36,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  key: const Key('record_keep'),
                  onPressed: _done == null
                      ? null
                      : () => Navigator.pop(context, _done),
                  child: const Text('Use it'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
