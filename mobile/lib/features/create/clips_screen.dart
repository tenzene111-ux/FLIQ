import 'dart:typed_data';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/ui/fliq_theme.dart';
import 'camera_screen.dart' show PickVideo;
import 'create_tools.dart';
import 'edit_commands.dart';
import 'smart_tools.dart';
import 'edit_draft.dart';

/// The new joined video after the clips were edited.
class JoinedVideo {
  const JoinedVideo({
    required this.path,
    required this.seconds,
    required this.hasAudio,
  });
  final String path;
  final double seconds;
  final bool hasAudio;
}

/// Picks a video from the gallery: the phone's, or a fake one from tests.
PickVideo pickVideoOf(BuildContext context) {
  try {
    return Provider.of<PickVideo>(context, listen: false);
  } on ProviderNotFoundException {
    return (source) => ImagePicker().pickVideo(source: source);
  }
}

/// Multi-clip editing, like TikTok's "Adjust clips": reorder by dragging,
/// trim or speed up each clip, delete clips, add more from the gallery, and
/// choose how one clip changes into the next. "Done" joins them again and
/// pops a [JoinedVideo] (or null if nothing changed).
class ClipsScreen extends StatefulWidget {
  const ClipsScreen({super.key, required this.draft});

  final EditDraft draft;

  @override
  State<ClipsScreen> createState() => _ClipsScreenState();
}

class _ClipsScreenState extends State<ClipsScreen> {
  EditDraft get d => widget.draft;
  late final List<RecordedClip> _clips = List.of(d.clips);
  late String _transition = d.transition;
  bool _changed = false;
  String? _busy;
  double? _progress;

  double get _total {
    final parts = [
      if (d.stitchOf != null) d.stitchSeconds,
      for (final c in _clips) c.finalSeconds,
    ];
    final sum = parts.fold<double>(0, (t, s) => t + s);
    final xf = clipTransitionById(_transition).xfade;
    if (xf == null || parts.length < 2) return sum;
    final shortest = parts.reduce((a, b) => a < b ? a : b);
    return sum - (parts.length - 1) * (shortest / 2).clamp(0.1, 0.4);
  }

  void _update(VoidCallback change) => setState(() {
    change();
    _changed = true;
  });

  Future<void> _addClip() async {
    final tools = mediaToolsOf(context);
    final file = await pickVideoOf(context)(ImageSource.gallery);
    if (file == null || !mounted) return;
    final info = await tools.probe(file.path);
    if (!mounted) return;
    if (info.seconds <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("That video couldn't be opened.")),
      );
      return;
    }
    _update(
      () => _clips.add(
        RecordedClip(
          path: file.path,
          seconds: info.seconds,
          hasAudio: info.hasAudio,
        ),
      ),
    );
  }

  Future<void> _editClip(int i) async {
    var clip = _clips[i];
    await showFliqSheet<void>(
      context,
      title: 'Clip ${i + 1}',
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) {
          void change(RecordedClip c) {
            clip = c;
            _update(() => _clips[i] = c);
            setSheet(() {});
          }

          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Keep ${_fmt(clip.cutStart)} – ${_fmt(clip.cutEnd)}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                RangeSlider(
                  key: const Key('clip_cut'),
                  values: RangeValues(clip.cutStart, clip.cutEnd),
                  max: clip.seconds,
                  activeColor: FliqColors.magenta,
                  onChanged: (r) {
                    if (r.end - r.start < 0.3) return;
                    change(clip.copyWith(cutStart: r.start, cutEnd: r.end));
                  },
                ),
                const SizedBox(height: 8),
                const Text(
                  'Speed',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final s in recordSpeeds)
                      ChoiceChip(
                        key: Key('clip_speed_$s'),
                        label: Text('${s}x'),
                        selected: (clip.speed - s).abs() < 0.001,
                        onSelected: (_) => change(clip.copyWith(speed: s)),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_clips.length > 1)
                  TextButton.icon(
                    key: const Key('clip_delete'),
                    onPressed: () {
                      _update(() => _clips.removeAt(i));
                      Navigator.of(context).pop();
                    },
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Delete clip'),
                    style: TextButton.styleFrom(
                      foregroundColor: FliqColors.danger,
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// Cuts the clips so each change lands on a beat of the chosen sound.
  Future<void> _beatSync() async {
    final tools = mediaToolsOf(context);
    final messenger = ScaffoldMessenger.of(context);
    final sound = d.sound;
    if (sound == null) return;
    setState(() {
      _busy = 'Listening for the beat';
      _progress = null;
    });
    try {
      var path = d.soundPath;
      if (path == null) {
        final ext = sound.audioUrl.split('?').first.split('.').last;
        path = await tools.download(
          sound.audioUrl,
          ext.length <= 4 ? ext : 'mp3',
        );
        d.soundPath = path;
      }
      final pcm = await tools.tempPath('pcm');
      if (!await tools.run((_) => pcmArgs(path!, pcm))) {
        throw StateError('decode failed');
      }
      final bytes = await File(pcm).readAsBytes();
      final samples = bytes.buffer.asInt16List(
        bytes.offsetInBytes,
        bytes.lengthInBytes ~/ 2,
      );
      final beats = detectBeats(Int16List.fromList(samples), 8000);
      if (!mounted) return;
      if (beats.length < 2) {
        messenger.showSnackBar(
          const SnackBar(content: Text("Couldn't hear a clear beat.")),
        );
        return;
      }
      final synced = beatSyncClips(_clips, beats);
      _update(() {
        _clips
          ..clear()
          ..addAll(synced);
      });
      messenger.showSnackBar(
        const SnackBar(
          key: Key('beat_synced'),
          content: Text('Clips now change on the beat. Tap Done to keep it.'),
        ),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text("Couldn't sync to the beat.")),
      );
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _done() async {
    if (!_changed) return Navigator.of(context).pop();
    final tools = mediaToolsOf(context);
    final total = _total;
    setState(() {
      _busy = 'Putting your clips together';
      _progress = 0;
    });
    try {
      final out = await tools.tempPath('mp4');
      final ok = await tools.run(
        (codec) => joinArgs(
          _clips,
          out,
          videoCodec: codec,
          duet: d.duetOf,
          stitch: d.stitchOf,
          stitchSeconds: d.stitchSeconds,
          transition: _transition,
          hd: d.hd,
        ),
        onSeconds: (s) {
          if (mounted) setState(() => _progress = (s / total).clamp(0, 1));
        },
      );
      if (!ok) throw StateError('join failed');
      final info = await tools.probe(out);
      d.clips = List.of(_clips);
      d.transition = _transition;
      if (!mounted) return;
      Navigator.of(context).pop(
        JoinedVideo(
          path: out,
          seconds: info.seconds > 0 ? info.seconds : total,
          hasAudio: info.hasAudio,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = null);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Couldn't join the clips. Try again.")),
      );
    }
  }

  static String _fmt(double s) => '${s.toStringAsFixed(1)}s';

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _busy == null,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Clips'),
          actions: [
            TextButton(
              key: const Key('clips_done'),
              onPressed: _busy == null ? _done : null,
              child: const Text('Done'),
            ),
          ],
        ),
        body: Stack(
          children: [
            Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Text(
                    '${_clips.length} clips · ${_fmt(_total)} · '
                    'drag to reorder, tap to trim or change speed',
                    style: const TextStyle(color: FliqColors.muted),
                  ),
                ),
                Expanded(
                  child: ReorderableListView.builder(
                    key: const Key('clips_list'),
                    itemCount: _clips.length,
                    onReorderItem: (from, to) =>
                        _update(() => _clips.insert(to, _clips.removeAt(from))),
                    itemBuilder: (context, i) {
                      final c = _clips[i];
                      return ListTile(
                        key: ValueKey('clip_${c.path}_$i'),
                        onTap: () => _editClip(i),
                        leading: Container(
                          width: 44,
                          height: 44,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            gradient: FliqColors.brandDiagonal,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '${i + 1}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        title: Text('Clip ${i + 1}'),
                        subtitle: Text(
                          [
                            _fmt(c.finalSeconds),
                            if ((c.speed - 1).abs() > 0.001) '${c.speed}x',
                            if (c.isCut) 'trimmed',
                          ].join(' · '),
                          style: const TextStyle(color: FliqColors.muted),
                        ),
                        trailing: const Icon(Icons.drag_handle),
                      );
                    },
                  ),
                ),
                if (d.sound != null && _clips.length > 1)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                    child: OutlinedButton.icon(
                      key: const Key('clips_beat_sync'),
                      onPressed: _busy == null ? _beatSync : null,
                      icon: const Icon(Icons.graphic_eq),
                      label: const Text('Sync clips to the beat'),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: OutlinedButton.icon(
                    key: const Key('clips_add'),
                    onPressed: _busy == null ? _addClip : null,
                    icon: const Icon(Icons.add),
                    label: const Text('Add a clip from your gallery'),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 6),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Transition between clips',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
                SafeArea(
                  top: false,
                  child: SizedBox(
                    height: 52,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      children: [
                        for (final t in clipTransitions)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: ChoiceChip(
                              key: Key('transition_${t.id}'),
                              label: Text(t.label),
                              selected: _transition == t.id,
                              onSelected: (_) =>
                                  _update(() => _transition = t.id),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if (_busy != null) BusyOverlay(label: _busy!, progress: _progress),
          ],
        ),
      ),
    );
  }
}
