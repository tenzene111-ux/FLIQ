import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/networking/api_client.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import 'create_tools.dart';
import 'edit_commands.dart';
import 'edit_draft.dart';
import 'sound_trim.dart';

/// Where an uploaded sound can come from: a song file, or a video's audio.
/// Each returns a file path on the phone, or null if the person backed out.
/// Tests provide their own through Provider.
class SoundSources {
  const SoundSources({required this.pickAudioFile, required this.pickVideo});

  final Future<String?> Function(MediaToolsPath temp) pickAudioFile;
  final Future<String?> Function() pickVideo;

  static final phone = SoundSources(
    pickAudioFile: _pickAudioFromFiles,
    pickVideo: () async =>
        (await ImagePicker().pickVideo(source: ImageSource.gallery))?.path,
  );

  static Future<String?> _pickAudioFromFiles(MediaToolsPath temp) async {
    final files = await FilePicker.pickFiles(type: FileType.audio);
    if (files.isEmpty) return null;
    final file = files.first;
    final direct = file.path;
    if (direct != null) return direct;
    // Android can hand back a content:// file: copy it somewhere FFmpeg reads.
    final ext = file.name.contains('.') ? file.name.split('.').last : 'audio';
    final path = await temp(ext);
    await File(path).writeAsBytes(await file.readAsBytes());
    return path;
  }
}

/// Makes a fresh temporary file path with the given extension.
typedef MediaToolsPath = Future<String> Function(String extension);

SoundSources soundSourcesOf(BuildContext context) {
  try {
    return Provider.of<SoundSources>(context, listen: false);
  } on ProviderNotFoundException {
    return SoundSources.phone;
  }
}

/// "Upload a sound": pick a song from the phone's music or a video, choose
/// which part to keep (up to a minute) on its waveform, name it, and upload
/// it for anyone to use. [from] is 'file' or 'video'; without it the person
/// is asked. Returns the new sound, or null if the person backed out or it
/// failed (they're told why).
Future<PickedSound?> uploadOwnSound(
  BuildContext context, {
  String? from,
}) async {
  from ??= await showFliqSheet<String>(
    context,
    title: 'Upload a sound',
    builder: (sheet) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          key: const Key('sound_from_file'),
          leading: const Icon(Icons.library_music_outlined),
          title: const Text('From a song or audio file'),
          onTap: () => Navigator.of(sheet).pop('file'),
        ),
        ListTile(
          key: const Key('sound_from_video'),
          leading: const Icon(Icons.video_library_outlined),
          title: const Text("From a video's sound"),
          onTap: () => Navigator.of(sheet).pop('video'),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Text(
            'Only upload sounds you own or have the rights to. '
            'You choose which part to keep, up to $maxSoundSeconds seconds.',
            style: TextStyle(color: FliqColors.muted, fontSize: 13),
          ),
        ),
      ],
    ),
  );
  if (from == null || !context.mounted) return null;

  final tools = mediaToolsOf(context);
  final api = context.read<FliqApi>();
  final sources = soundSourcesOf(context);
  final messenger = ScaffoldMessenger.of(context);
  void tell(String text) =>
      messenger.showSnackBar(SnackBar(content: Text(text)));

  final input = from == 'file'
      ? await sources.pickAudioFile(tools.tempPath)
      : await sources.pickVideo();
  if (input == null || !context.mounted) return null;

  // Choose which part of a long song to keep, as TikTok does.
  var cut = const SoundCut(0, maxSoundSeconds * 1.0);
  try {
    final whole = await tools.probe(input);
    if (!context.mounted) return null;
    if (whole.seconds > 1) {
      final picked = await adjustSound(
        context,
        path: input,
        soundSeconds: whole.seconds,
        length: math.min(whole.seconds, maxSoundSeconds * 1.0),
        lengths: const [15, 30, 60],
        title: 'Choose the part to use',
      );
      if (picked == null || !context.mounted) return null;
      cut = picked;
    }
  } catch (_) {
    // Can't read its length: keep the first minute.
  }
  if (!context.mounted) return null;

  final name = await _askName(context, _suggestedName(input, from));
  if (name == null || !context.mounted) return null;

  final progress = ValueNotifier<double?>(null);
  final status = ValueNotifier<String>('Preparing your sound…');
  final navigator = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        key: const Key('sound_upload_progress'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ValueListenableBuilder<String>(
              valueListenable: status,
              builder: (_, s, _) => Text(s),
            ),
            const SizedBox(height: 16),
            ValueListenableBuilder<double?>(
              valueListenable: progress,
              builder: (_, p, _) => LinearProgressIndicator(value: p),
            ),
          ],
        ),
      ),
    ),
  );

  try {
    final out = await tools.tempPath('m4a');
    final ok = await tools.run(
      (_) =>
          soundExtractArgs(input, out, start: cut.start, seconds: cut.length),
    );
    final made = File(out);
    if (!ok || !await made.exists() || await made.length() == 0) {
      throw const _NoSound();
    }
    final info = await tools.probe(out);
    if (!info.hasAudio && info.seconds <= 0) throw const _NoSound();
    final seconds = info.seconds <= 0
        ? maxSoundSeconds
        : info.seconds.round().clamp(
            1,
            cut.length.round().clamp(1, maxSoundSeconds),
          );
    status.value = 'Uploading…';
    final length = await made.length();
    final sound = await api.uploadSound(
      UploadFile(
        name: 'sound.m4a',
        contentType: 'audio/mp4',
        length: length,
        open: made.openRead,
      ),
      title: name,
      seconds: seconds,
      onProgress: (f) => progress.value = f,
    );
    navigator.pop();
    tell('Sound uploaded');
    return sound;
  } on _NoSound {
    navigator.pop();
    tell("That file doesn't have a sound we can use.");
  } on ApiException catch (e) {
    navigator.pop();
    tell(e.message);
  } catch (_) {
    navigator.pop();
    tell("Couldn't upload that sound. Try again.");
  } finally {
    progress.dispose();
    status.dispose();
  }
  return null;
}

class _NoSound implements Exception {
  const _NoSound();
}

String _suggestedName(String path, String from) {
  if (from == 'video') return 'My sound';
  final file = path.split(Platform.pathSeparator).last.split('/').last;
  final dot = file.lastIndexOf('.');
  final base = (dot > 0 ? file.substring(0, dot) : file).trim();
  // Temporary copies have number names; those aren't worth suggesting.
  if (base.isEmpty || RegExp(r'^[\d-]+$').hasMatch(base)) return 'My sound';
  return base.length > 80 ? base.substring(0, 80) : base;
}

Future<String?> _askName(BuildContext context, String suggested) {
  // Not disposed by hand: the dialog still uses it while it animates away.
  final controller = TextEditingController(text: suggested);
  return showDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Name your sound'),
      content: TextField(
        key: const Key('sound_name'),
        controller: controller,
        autofocus: true,
        maxLength: 80,
        decoration: const InputDecoration(hintText: 'My sound'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          key: const Key('sound_name_ok'),
          onPressed: () {
            final name = controller.text.trim();
            Navigator.of(dialog).pop(name.isEmpty ? 'My sound' : name);
          },
          child: const Text('Upload'),
        ),
      ],
    ),
  );
}

/// A small "Upload" pill for the sound library header.
class UploadSoundButton extends StatelessWidget {
  const UploadSoundButton({super.key, required this.onUploaded});

  final void Function(PickedSound sound) onUploaded;

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      key: const Key('upload_sound'),
      onPressed: () async {
        final sound = await uploadOwnSound(context);
        if (sound != null) onUploaded(sound);
      },
      icon: const Icon(Icons.upload_rounded, size: 18),
      label: const Text('Upload'),
      style: TextButton.styleFrom(foregroundColor: FliqColors.cyan),
    );
  }
}
