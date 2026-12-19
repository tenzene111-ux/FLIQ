import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/caption.dart';
import '../../core/networking/api_client.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../cocreate/co_editor_bar.dart';
import '../cocreate/co_session.dart';
import 'camera_screen.dart' show FilterStrip;
import 'clips_screen.dart';
import 'create_tools.dart';
import 'draft_json.dart';
import 'drafts.dart';
import 'edit_commands.dart';
import 'edit_draft.dart';
import '../feed/poll_sticker.dart';
import 'effects.dart';
import 'filters.dart';
import 'live_look.dart';
import 'overlay_painter.dart';
import 'post_screen.dart';
import 'smart_tools.dart';
import 'sound_picker.dart';
import 'sound_trim.dart';
import 'timeline_screen.dart';
import 'voice.dart';

/// The editor, like the website's: preview with filters, text and stickers
/// you can drag, trim, a sound and its volume. "Next" makes the finished
/// video on the phone and opens the post screen. Pops with the post status.
class EditorScreen extends StatefulWidget {
  const EditorScreen({
    super.key,
    required this.draft,
    this.draftId,
    this.session,
  });

  final EditDraft draft;

  /// Set when editing a shared FLIQ CO-CREATE project with others.
  final CoSession? session;

  /// Set when the editor was opened from a saved draft.
  final String? draftId;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  EditDraft get d => widget.draft;
  VideoPlayerController? _video;
  VideoPlayerController? _sound;
  VideoPlayerController? _voice;
  VoiceRecorder? _recorder;
  Timer? _recordTimer;
  bool _playing = true;
  String? _busy;
  double? _busyProgress;
  int _ids = 0;

  // Drag / pinch state for a layer.
  Object? _active;
  double _scaleAtStart = 1;

  // Undo / redo, and the saved draft this is (if any).
  late final DraftHistory _history;
  bool _restoring = false;
  String? _draftId;

  @override
  void initState() {
    super.initState();
    _draftId = widget.draftId;
    _history = DraftHistory(_snap());
    // New layer ids carry on after any the draft already has.
    for (final id in [
      ...d.texts.map((t) => t.id),
      ...d.stickers.map((s) => s.id),
    ]) {
      final n = int.tryParse(id.replaceAll(RegExp(r'[^0-9]'), ''));
      if (n != null && n >= _ids) _ids = n + 1;
    }
    _openVideo();
    _openSound();
    if (d.voicePath != null) _openVoice();
    final s = widget.session;
    if (s != null) {
      s.onRemote = _applyRemote;
      s.onConflicts = (c) => showCoConflicts(context, c);
      s.addListener(_coChanged);
      s.start();
      s.localChanged(draftToJson(d));
    }
  }

  // ---- Shared projects ----

  void _coChanged() {
    if (mounted) super.setState(() {});
  }

  /// Puts a change someone else saved into the open edit.
  Future<void> _applyRemote(Map<String, Object?> local) async {
    if (!mounted || _recording) return;
    await _restore(jsonEncode(local));
    _history.record(_snap());
  }

  /// Where the preview is, for comments about a moment.
  double get _nowSeconds =>
      (_video?.value.position.inMilliseconds ?? 0) / 1000.0;

  // ---- Undo / redo ----

  String _snap() => jsonEncode(draftToJson(d));

  /// Every change to the draft goes through setState, so each one is
  /// remembered (a drag is remembered once, when it ends).
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    if (!_restoring && _active == null && _history.record(_snap())) {
      widget.session?.localChanged(draftToJson(d));
    }
  }

  Future<void> _undo() => _restore(_history.undo());
  Future<void> _redo() => _restore(_history.redo());

  Future<void> _restore(String? json) async {
    if (json == null || _recording) return;
    final base = d.basePath;
    final sound = (d.sound?.id, d.soundPath);
    final voice = d.voicePath;
    _restoring = true;
    try {
      setState(
        () => applyDraftJson(
          d,
          Map<String, Object?>.from(jsonDecode(json) as Map),
        ),
      );
    } finally {
      _restoring = false;
    }
    if (d.basePath != base) {
      final old = _video;
      old?.removeListener(_loop);
      _restoring = true;
      setState(() => _video = null);
      _restoring = false;
      await old?.dispose();
      await _openVideo();
    } else {
      await _video?.setVolume(d.originalVolume);
    }
    if ((d.sound?.id, d.soundPath) != sound) {
      await _openSound();
    } else {
      await _sound?.setVolume(d.soundVolume);
    }
    if (d.voicePath != voice) {
      await _openVoice();
    } else {
      await _voice?.setVolume(d.voiceVolume);
    }
    await _restart();
  }

  // ---- Drafts and the timeline ----

  Future<void> _saveDraft() async {
    final tools = mediaToolsOf(context);
    final store = draftStoreOf(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final id = await store.save(
        d,
        id: _draftId,
        makeCover: (cover) async {
          await tools.run(
            (_) => coverArgs(d.basePath, cover, seconds: d.trimStart + 0.3),
          );
        },
      );
      _draftId = id;
      messenger.showSnackBar(
        const SnackBar(
          key: Key('draft_saved'),
          content: Text('Saved to Drafts. Find it under Create → Drafts.'),
        ),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text("Couldn't save the draft.")),
      );
    }
  }

  Future<void> _timeline() async {
    await _video?.pause();
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => TimelineScreen(draft: d, newId: () => 'l${_ids++}'),
      ),
    );
    if (!mounted) return;
    setState(() {});
    if (_playing) await _video?.play();
  }

  @override
  void dispose() {
    final s = widget.session;
    if (s != null) {
      s
        ..removeListener(_coChanged)
        ..onRemote = null
        ..onConflicts = null;
      unawaited(s.close());
    }
    _video?.removeListener(_loop);
    _video?.dispose();
    _sound?.dispose();
    _voice?.dispose();
    _recordTimer?.cancel();
    _recorder?.dispose();
    super.dispose();
  }

  Future<void> _openVideo() async {
    try {
      final v = VideoPlayerController.file(File(d.basePath));
      await v.initialize();
      if (!mounted) {
        await v.dispose();
        return;
      }
      await v.setVolume(d.originalVolume);
      v.addListener(_loop);
      setState(() => _video = v);
      await _restart();
    } catch (_) {
      // No preview (e.g. in tests); editing still works.
    }
  }

  Future<void> _openSound() async {
    final old = _sound;
    _sound = null;
    await old?.dispose();
    final s = d.sound;
    if (s == null || s.audioUrl.isEmpty) return;
    try {
      final p = VideoPlayerController.networkUrl(Uri.parse(s.audioUrl));
      await p.initialize();
      if (!mounted || d.sound?.id != s.id) {
        await p.dispose();
        return;
      }
      await p.setVolume(d.soundVolume);
      await p.setLooping(true);
      _sound = p;
      await _restart();
    } catch (_) {}
  }

  Future<void> _openVoice() async {
    final old = _voice;
    _voice = null;
    await old?.dispose();
    final path = d.voicePath;
    if (path == null) return;
    try {
      final p = VideoPlayerController.file(File(path));
      await p.initialize();
      if (!mounted || d.voicePath != path) {
        await p.dispose();
        return;
      }
      await p.setVolume(d.voiceVolume);
      _voice = p;
      await _restart();
    } catch (_) {}
  }

  void _loop() {
    final v = _video;
    if (v == null || !_playing || _recording) return;
    final at = v.value.position.inMilliseconds / 1000;
    if (at >= d.trimEnd - 0.05 || at < d.trimStart - 0.3) _restart();
  }

  Future<void> _restart() async {
    final ms = (d.trimStart * 1000).round();
    await _video?.seekTo(Duration(milliseconds: ms));
    await _sound?.seekTo(_soundPreviewAt());
    await _voice?.seekTo(Duration.zero);
    if (_playing) {
      await _video?.play();
      await _sound?.play();
      await _voice?.play();
    }
  }

  /// Where the added sound is when the trimmed video starts.
  Duration _soundPreviewAt() {
    var at = d.soundOffset < 0 ? 0.0 : d.soundOffset;
    final length = _sound?.value.duration.inMilliseconds ?? 0;
    if (length > 500) at %= length / 1000;
    return Duration(milliseconds: (at * 1000).round());
  }

  Future<void> _togglePlay() async {
    setState(() => _playing = !_playing);
    if (_playing) {
      await _video?.play();
      await _sound?.play();
      await _voice?.play();
    } else {
      await _video?.pause();
      await _sound?.pause();
      await _voice?.pause();
    }
  }

  // ---- Tools ----

  Future<void> _editText([TextLayer? layer]) async {
    final result = await showFliqSheet<_TextResult>(
      context,
      title: layer == null ? 'Add text' : 'Edit text',
      builder: (_) => _TextEditor(layer: layer),
    );
    if (result == null || !mounted) return;
    setState(() {
      if (result.delete) {
        d.texts.remove(layer);
      } else if (layer != null) {
        layer
          ..text = result.text
          ..color = result.color
          ..background = result.background;
      } else if (result.text.trim().isNotEmpty) {
        d.texts.add(
          TextLayer(
            id: 't${_ids++}',
            text: result.text.trim(),
            color: result.color,
            background: result.background,
          ),
        );
      }
    });
  }

  Future<void> _addSticker() async {
    final emoji = await showFliqSheet<String>(
      context,
      title: 'Stickers',
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final e in stickerEmojis)
              InkWell(
                key: Key('sticker_$e'),
                borderRadius: BorderRadius.circular(12),
                onTap: () => Navigator.of(context).pop(e),
                child: SizedBox(
                  width: 56,
                  height: 56,
                  child: Center(
                    child: Text(e, style: const TextStyle(fontSize: 34)),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    if (emoji == null || !mounted) return;
    setState(
      () => d.stickers.add(
        StickerLayer(
          id: 's${_ids++}',
          emoji: emoji,
          y: 0.35 + 0.05 * (d.stickers.length % 4),
        ),
      ),
    );
  }

  Future<void> _filters() async {
    await showFliqSheet<void>(
      context,
      title: 'Filters',
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: FilterStrip(
            selected: d.filterId,
            onSelected: (id) {
              setState(() => d.filterId = id);
              setSheet(() {});
            },
          ),
        ),
      ),
    );
  }

  Future<void> _trim() async {
    await showFliqSheet<void>(
      context,
      title: 'Trim',
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RangeSlider(
                key: const Key('trim_slider'),
                values: RangeValues(d.trimStart, d.trimEnd),
                min: 0,
                max: d.baseSeconds,
                activeColor: FliqColors.magenta,
                onChanged: (r) {
                  if (r.end - r.start < 1) return;
                  setState(() {
                    d.trimStart = r.start;
                    d.trimEnd = r.end;
                  });
                  setSheet(() {});
                },
                onChangeEnd: (_) => _restart(),
              ),
              Text(
                '${_fmt(d.trimStart)} – ${_fmt(d.trimEnd)}  ·  ${d.seconds.toStringAsFixed(1)}s',
                style: const TextStyle(color: FliqColors.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _chooseSound() async {
    final picked = await pickSound(context, current: d.sound);
    if (picked == null || !mounted) return;
    setState(() {
      if (picked.id != d.sound?.id) {
        d.soundPath = null;
        // A sound added here starts with the video.
        d.soundStart = -d.trimStart;
      }
      d.sound = picked;
      if (d.originalVolume > 0.5) d.originalVolume = 0.5;
    });
    await _video?.setVolume(d.originalVolume);
    await _openSound();
  }

  /// A copy of the added sound on the phone (fetched once).
  Future<String?> _soundFile() async {
    final s = d.sound;
    if (s == null) return null;
    if (d.soundPath != null) return d.soundPath;
    final tools = mediaToolsOf(context);
    try {
      final ext = s.audioUrl.split('?').first.split('.').last;
      d.soundPath = await tools.download(
        s.audioUrl,
        ext.length <= 4 ? ext : 'mp3',
      );
    } catch (_) {}
    return d.soundPath;
  }

  /// "Adjust sound": choose which part of the added sound plays.
  Future<void> _adjustSound() async {
    final s = d.sound;
    if (s == null) return;
    final tools = mediaToolsOf(context);
    final messenger = ScaffoldMessenger.of(context);
    await _sound?.pause();
    await _video?.pause();
    final file = await _soundFile();
    if (!mounted) return;
    if (file == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text("Couldn't get that sound.")),
      );
      return;
    }
    var total = s.seconds.toDouble();
    try {
      final info = await tools.probe(file);
      if (info.seconds > 0) total = info.seconds;
    } catch (_) {}
    if (!mounted) return;
    final cut = await adjustSound(
      context,
      path: file,
      soundSeconds: total,
      length: d.seconds,
      start: d.soundOffset < 0 ? 0 : d.soundOffset,
    );
    if (cut != null && mounted) {
      setState(() => d.soundStart = cut.start - d.trimStart);
    }
    await _restart();
  }

  /// The sound mixer: the video's own sound against the added sound and the
  /// voice-over, fades, which part of the sound plays, change or remove it.
  Future<void> _volume() async {
    await showFliqSheet<void>(
      context,
      title: 'Sound',
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) {
          void change(VoidCallback fn) {
            setState(fn);
            setSheet(() {});
          }

          Widget slider(
            String label,
            Key key,
            double value,
            ValueChanged<double> onChanged,
          ) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text(label)),
                  Text(
                    '${(value * 100).round()}%',
                    style: const TextStyle(color: FliqColors.muted),
                  ),
                ],
              ),
              Slider(
                key: key,
                value: value,
                max: 2,
                activeColor: FliqColors.magenta,
                onChanged: onChanged,
              ),
            ],
          );

          final sound = d.sound;
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                slider(
                  'Original sound',
                  const Key('volume_original'),
                  d.originalVolume,
                  (v) {
                    change(() => d.originalVolume = v);
                    _video?.setVolume(v.clamp(0, 1));
                  },
                ),
                if (d.voicePath != null)
                  slider(
                    'Voice-over',
                    const Key('volume_voice'),
                    d.voiceVolume,
                    (v) {
                      change(() => d.voiceVolume = v);
                      _voice?.setVolume(v.clamp(0, 1));
                    },
                  ),
                if (sound != null) ...[
                  slider(
                    'Added sound · ${sound.title}',
                    const Key('volume_sound'),
                    d.soundVolume,
                    (v) {
                      change(() => d.soundVolume = v);
                      _sound?.setVolume(v.clamp(0, 1));
                    },
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      ActionChip(
                        key: const Key('sound_mix_voice'),
                        avatar: const Icon(Icons.record_voice_over, size: 16),
                        label: const Text('Voice first'),
                        onPressed: () {
                          change(() {
                            d.originalVolume = 1;
                            d.soundVolume = 0.3;
                          });
                          _video?.setVolume(1);
                          _sound?.setVolume(0.3);
                        },
                      ),
                      ActionChip(
                        key: const Key('sound_mix_music'),
                        avatar: const Icon(Icons.music_note, size: 16),
                        label: const Text('Music only'),
                        onPressed: () {
                          change(() {
                            d.originalVolume = 0;
                            d.soundVolume = 1;
                          });
                          _video?.setVolume(0);
                          _sound?.setVolume(1);
                        },
                      ),
                      ActionChip(
                        key: const Key('sound_mix_even'),
                        avatar: const Icon(Icons.tune, size: 16),
                        label: const Text('Even'),
                        onPressed: () {
                          change(() {
                            d.originalVolume = 0.7;
                            d.soundVolume = 0.7;
                          });
                          _video?.setVolume(0.7);
                          _sound?.setVolume(0.7);
                        },
                      ),
                    ],
                  ),
                  SwitchListTile(
                    key: const Key('sound_fade_in'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Fade in'),
                    value: d.soundFadeIn,
                    activeThumbColor: FliqColors.magenta,
                    onChanged: (v) => change(() => d.soundFadeIn = v),
                  ),
                  SwitchListTile(
                    key: const Key('sound_fade_out'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Fade out'),
                    value: d.soundFadeOut,
                    activeThumbColor: FliqColors.magenta,
                    onChanged: (v) => change(() => d.soundFadeOut = v),
                  ),
                  Wrap(
                    spacing: 4,
                    children: [
                      TextButton.icon(
                        key: const Key('sound_adjust'),
                        onPressed: () {
                          Navigator.of(context).pop();
                          _adjustSound();
                        },
                        icon: const Icon(Icons.content_cut),
                        label: const Text('Choose the part'),
                      ),
                      TextButton.icon(
                        key: const Key('sound_change'),
                        onPressed: () {
                          Navigator.of(context).pop();
                          _chooseSound();
                        },
                        icon: const Icon(Icons.swap_horiz),
                        label: const Text('Change'),
                      ),
                      TextButton.icon(
                        key: const Key('sound_remove'),
                        onPressed: () {
                          setState(() {
                            d.sound = null;
                            d.soundPath = null;
                            d.soundStart = 0;
                          });
                          _openSound();
                          Navigator.of(context).pop();
                        },
                        icon: const Icon(Icons.music_off_outlined),
                        label: const Text('Remove'),
                      ),
                    ],
                  ),
                ] else
                  TextButton.icon(
                    key: const Key('sound_add'),
                    onPressed: () {
                      Navigator.of(context).pop();
                      _chooseSound();
                    },
                    icon: const Icon(Icons.library_music_outlined),
                    label: const Text('Add a sound'),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  // ---- Clips ----

  Future<void> _clipsTool() async {
    await _video?.pause();
    await _sound?.pause();
    await _voice?.pause();
    if (!mounted) return;
    final joined = await Navigator.of(context).push<JoinedVideo>(
      MaterialPageRoute(builder: (_) => ClipsScreen(draft: d)),
    );
    if (!mounted) return;
    if (joined != null) {
      setState(() {
        d.basePath = joined.path;
        d.baseSeconds = joined.seconds;
        d.baseHasAudio = joined.hasAudio;
        d.trimStart = 0;
        d.trimEnd = joined.seconds;
      });
      final old = _video;
      old?.removeListener(_loop);
      setState(() => _video = null);
      await old?.dispose();
      await _openVideo();
    } else {
      await _restart();
    }
  }

  // ---- Green screen ----

  Future<void> _greenScreen() async {
    final choice = await showModalBottomSheet<GreenBackground>(
      context: context,
      backgroundColor: FliqColors.surface,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Text(
                'Green screen: FLIQ finds you in the video and swaps what is '
                'behind you. It takes about a second for every 2 seconds of '
                'video.',
                style: TextStyle(color: Colors.white70),
              ),
            ),
            ListTile(
              key: const Key('greenscreen_photo'),
              leading: const Icon(Icons.image_outlined, color: Colors.white),
              title: const Text('Put a photo behind me'),
              onTap: () => Navigator.of(c).pop(GreenBackground.photo),
            ),
            ListTile(
              key: const Key('greenscreen_blur'),
              leading: const Icon(Icons.blur_on, color: Colors.white),
              title: const Text('Blur the background'),
              onTap: () => Navigator.of(c).pop(GreenBackground.blur),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    String? photo;
    if (choice == GreenBackground.photo) {
      photo = await pickPhotoOf(context)();
      if (photo == null || !mounted) return;
    }
    final tools = mediaToolsOf(context);
    final segmenter = segmenterOf(context);
    final messenger = ScaffoldMessenger.of(context);
    await _video?.pause();
    await _sound?.pause();
    await _voice?.pause();
    setState(() {
      _playing = false;
      _busy = 'Finding you in the video';
      _busyProgress = 0;
    });
    try {
      const fps = 15;
      final dir = Directory(
        (await tools.tempPath('d')).replaceAll(RegExp(r'\.d$'), ''),
      );
      await dir.create(recursive: true);
      if (!await tools.run(
        (_) => maskFramesArgs(d.basePath, '${dir.path}/f%05d.jpg', fps: fps),
      )) {
        throw StateError('frames failed');
      }
      final frames =
          (await dir.list().map((e) => e.path).toList())
              .where((p) => p.split('/').last.startsWith('f'))
              .toList()
            ..sort();
      if (frames.isEmpty) throw StateError('no frames');
      for (var i = 0; i < frames.length; i++) {
        final name = frames[i].split('/').last.substring(1).split('.').first;
        if (!await segmenter.mask(frames[i], '${dir.path}/m$name.png')) {
          throw StateError('mask failed');
        }
        if (mounted && i % 5 == 0) {
          setState(() => _busyProgress = 0.8 * i / frames.length);
        }
      }
      if (mounted) setState(() => _busy = 'Swapping the background');
      final out = await tools.tempPath('mp4');
      final ok = await tools.run(
        (codec) => greenScreenArgs(
          video: d.basePath,
          maskPattern: '${dir.path}/m%05d.png',
          maskFps: fps,
          out: out,
          videoCodec: codec,
          photo: photo,
          width: d.width,
          height: d.height,
        ),
        onSeconds: (s) {
          if (mounted) {
            setState(
              () => _busyProgress = 0.8 + 0.2 * (s / d.baseSeconds).clamp(0, 1),
            );
          }
        },
      );
      if (!ok) throw StateError('green screen failed');
      if (!mounted) return;
      final old = _video;
      old?.removeListener(_loop);
      setState(() {
        d.basePath = out;
        // The clips no longer match the video; re-editing them would undo
        // the green screen.
        d.clips = [];
        _video = null;
      });
      await old?.dispose();
      await _openVideo();
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text("Couldn't do the green screen. Try a shorter video."),
        ),
      );
    } finally {
      unawaited(segmenter.close());
      if (mounted) {
        setState(() {
          _busy = null;
          _busyProgress = null;
          _playing = true;
        });
        await _restart();
      }
    }
  }

  // ---- Text-to-speech ----

  Future<void> _ttsTool() async {
    final position = _video == null
        ? 0.0
        : (_video!.value.position.inMilliseconds / 1000 - d.trimStart).clamp(
            0.0,
            d.seconds,
          );
    await _video?.pause();
    if (!mounted) return;
    final result = await showModalBottomSheet<(String, String)>(
      context: context,
      isScrollControlled: true,
      backgroundColor: FliqColors.surface,
      builder: (_) => const _TtsSheet(),
    );
    if (result == null || !mounted) {
      if (_playing) await _video?.play();
      return;
    }
    final (text, voice) = result;
    final api = context.read<FliqApi>();
    final tools = mediaToolsOf(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _busy = 'Making the voice';
      _busyProgress = null;
    });
    try {
      final bytes = await api.tts(text, voice);
      final path = await tools.tempPath('mp3');
      await File(path).writeAsBytes(bytes);
      final info = await tools.probe(path);
      final length = info.seconds > 0 ? info.seconds : 3.0;
      if (!mounted) return;
      setState(() {
        d.texts.add(
          TextLayer(
            id: 't${_ids++}',
            text: text,
            y: 0.7,
            background: true,
            color: const Color(0xFFFFFFFF),
            start: position.toDouble(),
            end:
                (position + length + 0.3).clamp(0.0, d.seconds).toDouble() >=
                    d.seconds - 0.05
                ? null
                : position + length + 0.3,
            ttsPath: path,
            ttsVoice: voice,
          ),
        );
      });
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text("Couldn't make the voice. Try again.")),
      );
    } finally {
      if (mounted) setState(() => _busy = null);
      if (_playing) await _video?.play();
    }
  }

  // ---- Effects and beauty ----

  Future<void> _effectsTool() async {
    final preview = await showFliqSheet<bool>(
      context,
      title: 'Effects',
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 86,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final e in videoEffects)
                      GestureDetector(
                        key: Key('effect_${e.id}'),
                        onTap: () {
                          setState(() => d.effectId = e.id);
                          setSheet(() {});
                        },
                        child: Container(
                          width: 72,
                          margin: const EdgeInsets.only(right: 8),
                          decoration: BoxDecoration(
                            color: FliqColors.surface,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: d.effectId == e.id
                                  ? FliqColors.magenta
                                  : FliqColors.border,
                              width: 2,
                            ),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                e.emoji,
                                style: const TextStyle(fontSize: 26),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                e.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(
                d.beauty == 0 ? 'Beauty: off' : 'Beauty: level ${d.beauty}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Slider(
                key: const Key('beauty_level'),
                value: d.beauty.toDouble(),
                max: 3,
                divisions: 3,
                activeColor: FliqColors.magenta,
                onChanged: (v) {
                  setState(() => d.beauty = v.round());
                  setSheet(() {});
                },
              ),
              const Text(
                'Smoother skin and a brighter look. Effects and beauty are '
                'added when your video is made.',
                style: TextStyle(color: FliqColors.muted, fontSize: 13),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const Key('effects_preview'),
                  onPressed: d.effectId == 'none' && d.beauty == 0
                      ? null
                      : () => Navigator.of(context).pop(true),
                  icon: const Icon(Icons.play_circle_outline),
                  label: const Text('Preview the first 3 seconds'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (preview == true && mounted) await _previewLooks();
  }

  /// Renders a short, small preview of the effect and beauty, then plays it.
  Future<void> _previewLooks() async {
    final tools = mediaToolsOf(context);
    await _video?.pause();
    await _sound?.pause();
    await _voice?.pause();
    setState(() {
      _playing = false;
      _busy = 'Making a preview';
      _busyProgress = 0;
    });
    String? out;
    try {
      final path = await tools.tempPath('mp4');
      final ok = await tools.run(
        (codec) => looksPreviewArgs(d, path, videoCodec: codec),
        onSeconds: (s) {
          if (mounted) {
            setState(() => _busyProgress = (s / 3).clamp(0, 1).toDouble());
          }
        },
      );
      if (ok) out = path;
    } catch (_) {}
    if (!mounted) return;
    setState(() => _busy = null);
    if (out == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Couldn't make a preview. Try again.")),
      );
    } else {
      await showDialog<void>(
        context: context,
        builder: (_) => _LooksPreview(path: out!),
      );
    }
    if (!mounted) return;
    setState(() => _playing = true);
    await _restart();
  }

  // ---- Auto captions ----

  /// Makes captions from the current sound (and voice-over) on the server.
  Future<void> _makeCaptions() async {
    final tools = mediaToolsOf(context);
    final api = context.read<FliqApi>();
    final messenger = ScaffoldMessenger.of(context);
    await _video?.pause();
    await _sound?.pause();
    await _voice?.pause();
    setState(() {
      _playing = false;
      _busy = 'Listening for words';
      _busyProgress = null;
    });
    try {
      final out = await tools.tempPath('m4a');
      if (!await tools.run((_) => captionAudioArgs(d, out))) {
        throw StateError('audio failed');
      }
      final file = File(out);
      final lines = await api.transcribe(
        UploadFile(
          name: 'sound.m4a',
          contentType: 'audio/mp4',
          length: await file.length(),
          open: file.openRead,
        ),
      );
      if (!mounted) return;
      setState(() {
        d.captions = lines;
        d.captionsFrom = d.trimStart;
      });
      if (lines.isEmpty) {
        messenger.showSnackBar(
          const SnackBar(content: Text("We didn't hear any words to caption.")),
        );
      }
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text("Couldn't make captions. Try again.")),
      );
    } finally {
      if (mounted) {
        setState(() {
          _busy = null;
          _playing = true;
        });
        await _restart();
      }
    }
  }

  Future<void> _captionsTool() async {
    if (d.captions.isEmpty) {
      await _makeCaptions();
      if (!mounted || d.captions.isEmpty) return;
    }
    await showFliqSheet<void>(
      context,
      title: 'Captions',
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => SizedBox(
          height: MediaQuery.of(context).size.height * 0.55,
          child: Column(
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  'Tap a line to fix a word. Viewers see these while the '
                  'video plays.',
                  style: TextStyle(color: FliqColors.muted, fontSize: 13),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  key: const Key('captions_list'),
                  itemCount: d.captions.length,
                  itemBuilder: (context, i) {
                    final c = d.captions[i];
                    return ListTile(
                      key: Key('caption_line_$i'),
                      dense: true,
                      leading: Text(
                        _fmt(
                          (c.start + d.captionsFrom - d.trimStart)
                              .clamp(0, 9999)
                              .toDouble(),
                        ),
                        style: const TextStyle(color: FliqColors.muted),
                      ),
                      title: Text(c.text),
                      trailing: IconButton(
                        key: Key('caption_delete_$i'),
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () {
                          setState(() => d.captions.removeAt(i));
                          setSheet(() {});
                        },
                      ),
                      onTap: () async {
                        final text = await _editLine(c.text);
                        if (text == null) return;
                        setState(() => c.text = text);
                        setSheet(() {});
                      },
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Row(
                  children: [
                    TextButton.icon(
                      key: const Key('captions_remove'),
                      onPressed: () {
                        setState(() => d.captions = []);
                        Navigator.of(context).pop();
                      },
                      icon: const Icon(Icons.closed_caption_disabled_outlined),
                      label: const Text('Remove'),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      key: const Key('captions_redo'),
                      onPressed: () {
                        Navigator.of(context).pop();
                        setState(() => d.captions = []);
                        _captionsTool();
                      },
                      icon: const Icon(Icons.refresh),
                      label: const Text('Make again'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<String?> _editLine(String text) {
    final controller = TextEditingController(text: text);
    return showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Edit caption'),
        content: TextField(
          key: const Key('caption_edit'),
          controller: controller,
          autofocus: true,
          maxLength: 200,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('caption_save'),
            onPressed: () {
              final t = controller.text.trim();
              Navigator.of(dialog).pop(t.isEmpty ? null : t);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  // ---- Voice-over and voice effects ----

  bool get _recording => _recorder != null;

  /// Records the microphone while the trimmed video plays (silently, so the
  /// phone's speaker doesn't end up in the recording). Stops at the end.
  Future<void> _startVoiceOver() async {
    final tools = mediaToolsOf(context);
    final recorder = voiceRecorderOf(context);
    final path = await tools.tempPath('m4a');
    final ok = await recorder.start(path).catchError((_) => false);
    if (!mounted) return;
    if (!ok) {
      await recorder.dispose();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Allow the microphone to record a voice-over.'),
        ),
      );
      return;
    }
    await _voice?.pause();
    await _video?.setVolume(0);
    await _sound?.setVolume(0);
    setState(() {
      _recorder = recorder;
      _playing = true;
    });
    final ms = (d.trimStart * 1000).round();
    await _video?.seekTo(Duration(milliseconds: ms));
    await _sound?.seekTo(Duration.zero);
    await _video?.play();
    await _sound?.play();
    _recordTimer = Timer(
      Duration(milliseconds: (d.seconds * 1000).round()),
      _stopVoiceOver,
    );
  }

  Future<void> _stopVoiceOver() async {
    final recorder = _recorder;
    if (recorder == null) return;
    _recordTimer?.cancel();
    _recordTimer = null;
    setState(() => _recorder = null);
    String? path;
    try {
      path = await recorder.stop();
    } catch (_) {}
    await recorder.dispose();
    if (!mounted) return;
    if (path != null && await File(path).exists()) {
      setState(() => d.voicePath = path);
    }
    await _video?.setVolume(d.originalVolume);
    await _sound?.setVolume(d.soundVolume);
    await _openVoice();
    await _restart();
  }

  Future<void> _voiceTools() async {
    final record = await showFliqSheet<bool>(
      context,
      title: 'Voice',
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GradientButton(
                key: const Key('voice_record'),
                label: d.voicePath == null
                    ? 'Record voice-over'
                    : 'Record again',
                icon: Icons.mic,
                onPressed: () => Navigator.of(context).pop(true),
              ),
              const SizedBox(height: 6),
              const Text(
                'The video plays while you talk. Headphones give the '
                'clearest sound.',
                style: TextStyle(color: FliqColors.muted, fontSize: 13),
              ),
              if (d.voicePath != null) ...[
                const SizedBox(height: 12),
                const Text('Voice-over volume'),
                Slider(
                  key: const Key('voice_volume'),
                  value: d.voiceVolume,
                  activeColor: FliqColors.magenta,
                  onChanged: (v) {
                    setState(() => d.voiceVolume = v);
                    setSheet(() {});
                    _voice?.setVolume(v);
                  },
                ),
                TextButton.icon(
                  key: const Key('voice_remove'),
                  onPressed: () {
                    setState(() => d.voicePath = null);
                    _openVoice();
                    Navigator.of(context).pop();
                  },
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Remove voice-over'),
                ),
              ],
              const SizedBox(height: 12),
              const Text(
                'Voice effect',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in voiceEffects)
                    ChoiceChip(
                      key: Key('voice_fx_${e.id}'),
                      label: Text(e.label),
                      selected: d.voiceEffect == e.id,
                      onSelected: (_) {
                        setState(() => d.voiceEffect = e.id);
                        setSheet(() {});
                      },
                    ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'The effect changes the video\'s own sound and your '
                'voice-over (not added music). You\'ll hear it in the '
                'finished video.',
                style: TextStyle(color: FliqColors.muted, fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
    if (record == true && mounted) await _startVoiceOver();
  }

  // ---- Export ----

  String get _nextLabel {
    final s = widget.session;
    if (s == null || s.isOwner) return 'Next';
    return s.suggestOnly ? 'Suggest' : 'Done';
  }

  /// Next posts it; in a shared project only the owner posts, editors are
  /// done (their changes are already saved), commenters send a suggestion.
  Future<void> _nextAction() async {
    final s = widget.session;
    if (s == null || s.isOwner) return _next();
    if (!s.suggestOnly) {
      await s.saveNow();
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final note = await askSuggestionNote(context);
    if (note == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    setState(() => _busy = 'Sending your suggestion');
    try {
      await s.suggest(note, draftToJson(d));
      messenger.showSnackBar(
        const SnackBar(content: Text('Suggestion sent to the editors.')),
      );
      nav.pop();
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _next() async {
    if (_recording) await _stopVoiceOver();
    if (!mounted) return;
    final tools = mediaToolsOf(context);
    await _video?.pause();
    await _sound?.pause();
    await _voice?.pause();
    setState(() {
      _playing = false;
      _busy = 'Making your video';
      _busyProgress = 0;
    });
    try {
      final sound = d.sound;
      if (sound != null && d.soundPath == null && sound.audioUrl.isNotEmpty) {
        final ext = sound.audioUrl.split('?').first.split('.').last;
        d.soundPath = await tools.download(
          sound.audioUrl,
          ext.length <= 4 ? ext : 'mp3',
        );
      }
      final overlays = <TimedOverlay>[];
      for (final g in overlayGroups(d)) {
        if (g.start >= d.seconds) continue;
        final png = await renderOverlayPng(g.texts, g.stickers);
        final path = await tools.tempPath('png');
        await File(path).writeAsBytes(png);
        overlays.add(TimedOverlay(path, start: g.start, end: g.end));
      }
      final out = await tools.tempPath('mp4');
      final ok = await tools.run(
        (codec) => exportArgs(d, out, videoCodec: codec, overlays: overlays),
        onSeconds: (s) {
          if (mounted) {
            setState(() => _busyProgress = (s / d.seconds).clamp(0, 1));
          }
        },
      );
      if (!ok) throw StateError('export failed');

      String? cover;
      final coverPath = await tools.tempPath('jpg');
      if (await tools.run((_) => coverArgs(out, coverPath)) &&
          await File(coverPath).exists()) {
        cover = coverPath;
      }
      if (!mounted) return;
      setState(() => _busy = null);
      // The local draft is only deleted once the background upload has gone
      // through, so a failed post can still be opened from Drafts.
      final store = draftStoreOf(context);
      final draftId = _draftId;
      final status = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => PostScreen.video(
            videoPath: out,
            seconds: d.seconds,
            coverPath: cover,
            draft: d,
            onPosted: widget.session?.isOwner == true
                ? widget.session!.publish
                : null,
            afterPost: draftId == null ? null : () => store.delete(draftId),
          ),
        ),
      );
      if (status != null && mounted) {
        Navigator.of(context).pop(status);
      } else if (mounted) {
        setState(() => _playing = true);
        await _restart();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = null;
        _playing = true;
      });
      await _restart();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Couldn't make the video. Try again.")),
      );
    }
  }

  static String _fmt(double s) {
    final m = s ~/ 60;
    final sec = (s % 60).toStringAsFixed(1).padLeft(4, '0');
    return '$m:$sec';
  }

  /// Adds, edits or removes the poll / question sticker.
  Future<void> _pollTool() async {
    if (d.poll != null) {
      final pick = await showModalBottomSheet<String>(
        context: context,
        builder: (sheet) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Edit poll'),
                onTap: () => Navigator.of(sheet).pop('edit'),
              ),
              ListTile(
                key: const Key('poll_remove'),
                leading: const Icon(Icons.delete_outline),
                title: const Text('Remove poll'),
                onTap: () => Navigator.of(sheet).pop('remove'),
              ),
            ],
          ),
        ),
      );
      if (pick == 'remove') {
        setState(() => d.poll = null);
        return;
      }
      if (pick != 'edit' || !mounted) return;
    }
    final poll = await showPollEditor(context, current: d.poll);
    if (poll != null && mounted) setState(() => d.poll = poll);
  }

  @override
  Widget build(BuildContext context) {
    final filter = filterById(d.filterId);
    return PopScope(
      canPop: _busy == null,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            SafeArea(
              child: Column(
                children: [
                  Expanded(
                    child: Center(
                      child: AspectRatio(
                        aspectRatio: 9 / 16,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: LayoutBuilder(
                            builder: (context, box) => Stack(
                              fit: StackFit.expand,
                              children: [
                                _canvas(box.biggest, filter),
                                // Viewers will see the poll here (not
                                // burned into the video; they can tap it).
                                if (d.poll != null)
                                  Align(
                                    alignment: const Alignment(0, -0.4),
                                    child: GestureDetector(
                                      onTap: _pollTool,
                                      child: FittedBox(
                                        child: PollSticker(poll: d.poll!),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                    child: Row(
                      children: [
                        if (d.sound != null)
                          Expanded(
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.music_note,
                                  size: 16,
                                  color: Colors.white70,
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    d.sound!.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          )
                        else
                          const Spacer(),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: _nextLabel == 'Suggest' ? 160 : 130,
                          child: GradientButton(
                            key: const Key('editor_next'),
                            label: _nextLabel,
                            height: 46,
                            onPressed: _nextAction,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (widget.session != null)
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.only(left: 12, top: 52),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: CoEditorBar(
                      session: widget.session!,
                      nowSeconds: () => _nowSeconds,
                    ),
                  ),
                ),
              ),
            SafeArea(
              child: Align(
                alignment: Alignment.topLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      key: const Key('editor_back'),
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(
                        Icons.arrow_back_ios_new,
                        color: Colors.white,
                      ),
                    ),
                    IconButton(
                      key: const Key('editor_undo'),
                      tooltip: 'Undo',
                      onPressed: _history.canUndo ? _undo : null,
                      icon: const Icon(Icons.undo),
                      color: Colors.white,
                      disabledColor: Colors.white30,
                    ),
                    IconButton(
                      key: const Key('editor_redo'),
                      tooltip: 'Redo',
                      onPressed: _history.canRedo ? _redo : null,
                      icon: const Icon(Icons.redo),
                      color: Colors.white,
                      disabledColor: Colors.white30,
                    ),
                    IconButton(
                      key: const Key('editor_save_draft'),
                      tooltip: 'Save draft',
                      onPressed: _busy == null ? _saveDraft : null,
                      icon: const Icon(Icons.bookmark_add_outlined),
                      color: Colors.white,
                    ),
                  ],
                ),
              ),
            ),
            SafeArea(
              child: Align(
                alignment: Alignment.topRight,
                child: Padding(
                  // Stops above the Next bar so the tools never cover it.
                  padding: const EdgeInsets.only(right: 14, top: 6, bottom: 76),
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        if (d.clips.isNotEmpty)
                          ToolButton(
                            key: const Key('tool_clips'),
                            icon: Icons.view_timeline_outlined,
                            label: 'Clips',
                            active: d.clips.length > 1,
                            onTap: _clipsTool,
                          ),
                        ToolButton(
                          key: const Key('tool_text'),
                          icon: Icons.text_fields,
                          label: 'Text',
                          onTap: () => _editText(),
                        ),
                        ToolButton(
                          key: const Key('tool_stickers'),
                          icon: Icons.emoji_emotions_outlined,
                          label: 'Stickers',
                          onTap: _addSticker,
                        ),
                        ToolButton(
                          key: const Key('tool_filters'),
                          icon: Icons.auto_awesome_outlined,
                          label: 'Filters',
                          active: d.filterId != 'none',
                          onTap: _filters,
                        ),
                        ToolButton(
                          key: const Key('tool_effects'),
                          icon: Icons.auto_fix_high_outlined,
                          label: 'Effects',
                          active: d.effectId != 'none' || d.beauty > 0,
                          onTap: _effectsTool,
                        ),
                        ToolButton(
                          key: const Key('tool_trim'),
                          icon: Icons.content_cut,
                          label: 'Trim',
                          onTap: _trim,
                        ),
                        if (d.duetOf == null)
                          ToolButton(
                            key: const Key('tool_sound'),
                            icon: Icons.music_note_outlined,
                            label: 'Sound',
                            active: d.sound != null,
                            onTap: _chooseSound,
                          ),
                        ToolButton(
                          key: const Key('tool_voice'),
                          icon: Icons.mic_none,
                          label: 'Voice',
                          active:
                              d.voicePath != null || d.voiceEffect != 'none',
                          onTap: _voiceTools,
                        ),
                        ToolButton(
                          key: const Key('tool_captions'),
                          icon: Icons.closed_caption_outlined,
                          label: 'Captions',
                          active: d.captions.isNotEmpty,
                          onTap: _captionsTool,
                        ),
                        if (d.hasOverlay)
                          ToolButton(
                            key: const Key('tool_timeline'),
                            icon: Icons.view_week_outlined,
                            label: 'Timeline',
                            onTap: _timeline,
                          ),
                        ToolButton(
                          key: const Key('tool_volume'),
                          icon: Icons.volume_up_outlined,
                          label: 'Sound mix',
                          onTap: _volume,
                        ),
                        ToolButton(
                          key: const Key('tool_tts'),
                          icon: Icons.record_voice_over_outlined,
                          label: 'Read aloud',
                          active: d.texts.any((t) => t.ttsPath != null),
                          onTap: _ttsTool,
                        ),
                        ToolButton(
                          key: const Key('tool_greenscreen'),
                          icon: Icons.person_outline,
                          label: 'Green screen',
                          onTap: _greenScreen,
                        ),
                        ToolButton(
                          key: const Key('tool_poll'),
                          icon: Icons.poll_outlined,
                          label: 'Poll',
                          active: d.poll != null,
                          onTap: _pollTool,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (_recording)
              Positioned(
                left: 0,
                right: 0,
                bottom: 40,
                child: Center(
                  child: GestureDetector(
                    key: const Key('voice_stop'),
                    onTap: _stopVoiceOver,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: FliqColors.danger,
                        borderRadius: BorderRadius.circular(30),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.stop, color: Colors.white),
                          SizedBox(width: 8),
                          Text(
                            'Recording… tap to stop',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (_busy != null)
              BusyOverlay(label: _busy!, progress: _busyProgress),
          ],
        ),
      ),
    );
  }

  Widget _canvas(Size size, VideoFilter filter) {
    final v = _video;
    Widget video = v != null && v.value.isInitialized
        ? liveLook(
            build: () => FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: v.value.size.width,
                height: v.value.size.height,
                child: VideoPlayer(v),
              ),
            ),
            effectId: d.effectId,
            beauty: d.beauty,
          )
        : const ColoredBox(color: FliqColors.surface);
    if (!filter.isNone) {
      video = ColorFiltered(
        colorFilter: ColorFilter.matrix(filter.matrix),
        child: video,
      );
    }
    return GestureDetector(
      onTap: _togglePlay,
      child: Stack(
        fit: StackFit.expand,
        children: [
          video,
          if (_video == null)
            ..._layers(size, null)
          else
            ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: _video!,
              builder: (context, value, _) => Stack(
                fit: StackFit.expand,
                children: _layers(
                  size,
                  value.position.inMilliseconds / 1000 - d.trimStart,
                ),
              ),
            ),
          if (d.captions.isNotEmpty && _video != null)
            Positioned(
              left: 16,
              right: 16,
              bottom: size.height * 0.18,
              child: IgnorePointer(
                child: ValueListenableBuilder<VideoPlayerValue>(
                  valueListenable: _video!,
                  builder: (context, value, _) {
                    final line = captionAt(
                      d.captions,
                      value.position.inMilliseconds / 1000 - d.captionsFrom,
                    );
                    if (line == null) return const SizedBox.shrink();
                    return Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        color: Colors.black54,
                        child: Text(
                          line,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          if (!_playing)
            const Center(
              child: Icon(
                Icons.play_arrow_rounded,
                size: 72,
                color: Colors.white70,
              ),
            ),
        ],
      ),
    );
  }

  /// Text and stickers showing at [at] seconds of the finished video
  /// (all of them when [at] is null, or while one is being dragged).
  List<Widget> _layers(Size size, double? at) {
    bool shows(Object l, bool Function(double) showsAt) =>
        at == null || !_playing || _active == l || showsAt(at);
    return [
      for (final s in d.stickers)
        if (shows(s, s.showsAt))
          _layer(size, s, s.x, s.y, _stickerView(s, size)),
      for (final t in d.texts)
        if (shows(t, t.showsAt)) _layer(size, t, t.x, t.y, _textView(t, size)),
    ];
  }

  Widget _stickerView(StickerLayer s, Size size) => Text(
    s.emoji,
    style: TextStyle(fontSize: stickerSizeFor(size.height, s.scale)),
  );

  Widget _textView(TextLayer t, Size size) {
    final text = Text(
      t.text,
      textAlign: TextAlign.center,
      style: layerTextStyle(t, size.height),
    );
    if (!t.background) {
      return ConstrainedBox(
        constraints: BoxConstraints(maxWidth: size.width * 0.86),
        child: text,
      );
    }
    final pad = textSizeFor(size.height, t.scale) * 0.3;
    return Container(
      constraints: BoxConstraints(maxWidth: size.width * 0.86 + pad * 2),
      padding: EdgeInsets.all(pad),
      decoration: BoxDecoration(
        color: t.color,
        borderRadius: BorderRadius.circular(pad),
      ),
      child: text,
    );
  }

  /// A layer centred at (x, y) that can be dragged and pinched.
  Widget _layer(Size size, Object layer, double x, double y, Widget child) {
    return Positioned(
      left: 0,
      top: 0,
      child: FractionalTranslation(
        translation: const Offset(-0.5, -0.5),
        child: Transform.translate(
          offset: Offset(x * size.width, y * size.height),
          child: GestureDetector(
            key: Key(
              'layer_${layer is TextLayer ? layer.id : (layer as StickerLayer).id}',
            ),
            onTap: layer is TextLayer ? () => _editText(layer) : null,
            onLongPress: () => setState(() {
              d.texts.remove(layer);
              d.stickers.remove(layer);
            }),
            onScaleEnd: (_) {
              if (_active != layer) return;
              _active = null;
              setState(() {});
            },
            onScaleStart: (_) {
              _active = layer;
              _scaleAtStart = layer is TextLayer
                  ? layer.scale
                  : (layer as StickerLayer).scale;
            },
            onScaleUpdate: (u) {
              if (_active != layer) return;
              setState(() {
                final dx = u.focalPointDelta.dx / size.width;
                final dy = u.focalPointDelta.dy / size.height;
                final scale = (_scaleAtStart * u.scale).clamp(0.4, 4.0);
                if (layer is TextLayer) {
                  layer
                    ..x = (layer.x + dx).clamp(0.05, 0.95)
                    ..y = (layer.y + dy).clamp(0.05, 0.95)
                    ..scale = scale;
                } else if (layer is StickerLayer) {
                  layer
                    ..x = (layer.x + dx).clamp(0.05, 0.95)
                    ..y = (layer.y + dy).clamp(0.05, 0.95)
                    ..scale = scale;
                }
              });
            },
            child: child,
          ),
        ),
      ),
    );
  }
}

class _TextResult {
  const _TextResult(
    this.text,
    this.color,
    this.background, {
    this.delete = false,
  });
  final String text;
  final Color color;
  final bool background;
  final bool delete;
}

class _TextEditor extends StatefulWidget {
  const _TextEditor({this.layer});
  final TextLayer? layer;

  @override
  State<_TextEditor> createState() => _TextEditorState();
}

class _TextEditorState extends State<_TextEditor> {
  late final _controller = TextEditingController(text: widget.layer?.text);
  late Color _color = widget.layer?.color ?? textColors.first;
  late bool _background = widget.layer?.background ?? false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('text_input'),
            controller: _controller,
            autofocus: true,
            maxLength: 120,
            maxLines: 3,
            minLines: 1,
            decoration: const InputDecoration(hintText: 'Type something'),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                GestureDetector(
                  key: const Key('text_background'),
                  onTap: () => setState(() => _background = !_background),
                  child: Container(
                    width: 36,
                    height: 36,
                    margin: const EdgeInsets.only(right: 10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      color: _background ? Colors.white : Colors.transparent,
                      border: Border.all(color: Colors.white54),
                    ),
                    child: Icon(
                      Icons.format_color_fill,
                      size: 18,
                      color: _background ? Colors.black : Colors.white,
                    ),
                  ),
                ),
                for (final c in textColors)
                  GestureDetector(
                    onTap: () => setState(() => _color = c),
                    child: Container(
                      width: 30,
                      height: 30,
                      margin: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: c,
                        border: Border.all(
                          color: c == _color
                              ? FliqColors.magenta
                              : Colors.white38,
                          width: c == _color ? 3 : 1.5,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              if (widget.layer != null)
                TextButton.icon(
                  onPressed: () => Navigator.of(context)
                      .pop(_TextResult('', _color, _background, delete: true)),
                  icon: const Icon(
                    Icons.delete_outline,
                    color: FliqColors.danger,
                  ),
                  label: const Text(
                    'Delete',
                    style: TextStyle(color: FliqColors.danger),
                  ),
                ),
              const Spacer(),
              SizedBox(
                width: 120,
                child: GradientButton(
                  key: const Key('text_done'),
                  label: 'Done',
                  height: 42,
                  onPressed: () => Navigator.of(context)
                      .pop(_TextResult(_controller.text, _color, _background)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A file as a data: URL (for the cover picture).
Future<String> dataUrlOf(String path, String type) async =>
    'data:$type;base64,${base64Encode(await File(path).readAsBytes())}';

/// Plays an effects preview in a loop.
class _LooksPreview extends StatefulWidget {
  const _LooksPreview({required this.path});
  final String path;

  @override
  State<_LooksPreview> createState() => _LooksPreviewState();
}

class _LooksPreviewState extends State<_LooksPreview> {
  VideoPlayerController? _player;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      final p = VideoPlayerController.file(File(widget.path));
      await p.initialize();
      if (!mounted) {
        await p.dispose();
        return;
      }
      await p.setLooping(true);
      await p.play();
      setState(() => _player = p);
    } catch (_) {}
  }

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = _player;
    return Dialog(
      key: const Key('effects_preview_dialog'),
      backgroundColor: Colors.black,
      clipBehavior: Clip.antiAlias,
      child: AspectRatio(
        aspectRatio: 9 / 16,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (p != null)
              VideoPlayer(p)
            else
              const Center(child: CircularProgressIndicator()),
            Align(
              alignment: Alignment.topRight,
              child: IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Write a line and pick a voice for text-to-speech.
class _TtsSheet extends StatefulWidget {
  const _TtsSheet();

  @override
  State<_TtsSheet> createState() => _TtsSheetState();
}

class _TtsSheetState extends State<_TtsSheet> {
  final _text = TextEditingController();
  String _voice = ttsVoices.first.$1;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        16 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Read text aloud',
            style: TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'It starts where the video is paused, and the text shows while it '
            'speaks.',
            style: TextStyle(color: Colors.white70, fontSize: 13),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('tts_text'),
            controller: _text,
            maxLength: 300,
            maxLines: 3,
            minLines: 1,
            autofocus: true,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(hintText: 'What should it say?'),
            onChanged: (_) => setState(() {}),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (id, label) in ttsVoices)
                ChoiceChip(
                  key: Key('tts_voice_$id'),
                  label: Text(label),
                  selected: _voice == id,
                  onSelected: (_) => setState(() => _voice = id),
                ),
            ],
          ),
          const SizedBox(height: 14),
          GradientButton(
            key: const Key('tts_add'),
            label: 'Add voice',
            onPressed: _text.text.trim().isEmpty
                ? null
                : () => Navigator.of(context).pop((_text.text.trim(), _voice)),
          ),
        ],
      ),
    );
  }
}
