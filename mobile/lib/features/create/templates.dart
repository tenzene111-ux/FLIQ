import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/ui/fliq_theme.dart';
import 'create_tools.dart';
import 'edit_commands.dart';
import 'edit_draft.dart';
import 'editor_screen.dart';

/// A ready-made video style: drop in photos or videos and it cuts them to
/// a rhythm with its own transition, look and title. FLIQ's own designs.
class VideoTemplate {
  const VideoTemplate({
    required this.id,
    required this.name,
    required this.emoji,
    required this.slots,
    required this.slotSeconds,
    this.transition = 'none',
    this.filterId = 'none',
    this.effectId = 'none',
    this.title,
    this.colors = const [FliqColors.purple, FliqColors.magenta],
  });

  final String id;
  final String name;
  final String emoji;

  /// How many photos/videos it uses, and how long each one shows.
  final int slots;
  final double slotSeconds;
  final String transition;
  final String filterId;
  final String effectId;

  /// Text placed on the video (the creator can edit it afterwards).
  final String? title;
  final List<Color> colors;

  double get seconds {
    final overlap = transition == 'none' || slots < 2
        ? 0
        : (slotSeconds / 2).clamp(0.1, 0.4);
    return slots * slotSeconds - (slots - 1) * overlap;
  }
}

const videoTemplates = [
  VideoTemplate(
    id: 'recap',
    name: 'Quick recap',
    emoji: '⚡',
    slots: 6,
    slotSeconds: 1.2,
    transition: 'zoom',
    filterId: 'vivid',
    title: 'Recap ✨',
  ),
  VideoTemplate(
    id: 'memories',
    name: 'Slow memories',
    emoji: '🌙',
    slots: 4,
    slotSeconds: 2.5,
    transition: 'fade',
    filterId: 'warm',
    effectId: 'dream',
    title: 'Memories',
    colors: [Color(0xFF6D28D9), Color(0xFFF59E0B)],
  ),
  VideoTemplate(
    id: 'glitch',
    name: 'Glitch drop',
    emoji: '👾',
    slots: 8,
    slotSeconds: 0.7,
    effectId: 'glitch',
    colors: [Color(0xFF22D3EE), Color(0xFFEC4899)],
  ),
  VideoTemplate(
    id: 'tape',
    name: 'Retro tape',
    emoji: '📼',
    slots: 4,
    slotSeconds: 2,
    transition: 'wipe',
    filterId: 'vintage',
    effectId: 'vhs',
    title: 'Throwback',
    colors: [Color(0xFF92400E), Color(0xFFDB2777)],
  ),
  VideoTemplate(
    id: 'travel',
    name: 'Travel diary',
    emoji: '🏔️',
    slots: 5,
    slotSeconds: 1.8,
    transition: 'slide',
    filterId: 'vivid',
    title: 'Travel diary 🌏',
    colors: [Color(0xFF0EA5E9), Color(0xFF10B981)],
  ),
  VideoTemplate(
    id: 'mono',
    name: 'Black & white',
    emoji: '🎞️',
    slots: 4,
    slotSeconds: 2,
    transition: 'fade',
    filterId: 'bw',
    effectId: 'spotlight',
    colors: [Color(0xFF111827), Color(0xFF9CA3AF)],
  ),
  VideoTemplate(
    id: 'mirror',
    name: 'Mirror mood',
    emoji: '🪞',
    slots: 3,
    slotSeconds: 2,
    transition: 'circle',
    effectId: 'mirror',
    colors: [Color(0xFF8B5CF6), Color(0xFF22D3EE)],
  ),
];

/// Picks photos and videos from the gallery (tests provide their own).
typedef PickMedia = Future<List<XFile>> Function(int limit);

PickMedia pickMediaOf(BuildContext context) {
  try {
    return Provider.of<PickMedia>(context, listen: false);
  } on ProviderNotFoundException {
    return (limit) => ImagePicker().pickMultipleMedia(limit: limit);
  }
}

const _photoExtensions = {'jpg', 'jpeg', 'png', 'webp', 'heic', 'heif', 'gif'};

bool _isPhoto(XFile f) {
  final type = f.mimeType;
  if (type != null) return type.startsWith('image/');
  return _photoExtensions.contains(f.path.split('.').last.toLowerCase());
}

/// Choose a template, pick photos/videos, and get an edited video in the
/// editor. Pops with the post status once something is posted.
class TemplatesScreen extends StatefulWidget {
  const TemplatesScreen({super.key});

  @override
  State<TemplatesScreen> createState() => _TemplatesScreenState();
}

class _TemplatesScreenState extends State<TemplatesScreen> {
  String? _busy;
  double? _progress;

  Future<void> _use(VideoTemplate t) async {
    final tools = mediaToolsOf(context);
    final messenger = ScaffoldMessenger.of(context);
    List<XFile> picked;
    try {
      picked = await pickMediaOf(context)(t.slots);
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text("Couldn't open your gallery. Check FLIQ can use it."),
        ),
      );
      return;
    }
    if (picked.isEmpty || !mounted) return;
    setState(() {
      _busy = 'Making your ${t.name.toLowerCase()} video';
      _progress = 0;
    });
    try {
      // Fewer picks than slots: go round them again.
      final clips = <RecordedClip>[];
      final ready = <String, RecordedClip>{};
      for (var i = 0; i < t.slots; i++) {
        final f = picked[i % picked.length];
        var base = ready[f.path];
        if (base == null) {
          if (_isPhoto(f)) {
            final out = await tools.tempPath('mp4');
            final seconds = t.slotSeconds + 0.5;
            if (!await tools.run(
              (codec) => photoClipArgs(f.path, out, seconds, videoCodec: codec),
            )) {
              throw StateError('photo failed');
            }
            base = RecordedClip(path: out, seconds: seconds, hasAudio: false);
          } else {
            final info = await tools.probe(f.path);
            if (info.seconds <= 0) throw StateError('bad video');
            base = RecordedClip(
              path: f.path,
              seconds: info.seconds,
              hasAudio: info.hasAudio,
            );
          }
          ready[f.path] = base;
        }
        // Each reuse of a video shows a later part of it.
        final uses = clips.where((c) => c.path == base!.path).length;
        final start = base.seconds <= t.slotSeconds
            ? 0.0
            : (uses * t.slotSeconds) % (base.seconds - t.slotSeconds);
        final end = (start + t.slotSeconds).clamp(0.1, base.seconds);
        clips.add(base.copyWith(cutStart: start, cutEnd: end.toDouble()));
        if (mounted) setState(() => _progress = (i + 1) / (t.slots * 2));
      }

      final out = await tools.tempPath('mp4');
      final ok = await tools.run(
        (codec) => joinArgs(
          clips,
          out,
          videoCodec: codec,
          transition: t.transition,
          hd: true,
        ),
        onSeconds: (s) {
          if (mounted) {
            setState(() => _progress = 0.5 + (s / t.seconds).clamp(0, 1) / 2);
          }
        },
      );
      if (!ok) throw StateError('join failed');
      final info = await tools.probe(out);
      final draft =
          EditDraft(
              basePath: out,
              baseSeconds: info.seconds > 0 ? info.seconds : t.seconds,
              baseHasAudio: info.hasAudio,
            )
            ..clips = clips
            ..transition = t.transition
            ..filterId = t.filterId
            ..effectId = t.effectId;
      if (t.title != null) {
        draft.texts.add(
          TextLayer(id: 'title', text: t.title!, y: 0.2, background: true),
        );
      }
      if (!mounted) return;
      setState(() => _busy = null);
      final status = await Navigator.of(context).push<String>(
        MaterialPageRoute(builder: (_) => EditorScreen(draft: draft)),
      );
      if (status != null && mounted) Navigator.of(context).pop(status);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = null);
      messenger.showSnackBar(
        const SnackBar(
          content: Text("Couldn't make that video. Try other photos or clips."),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _busy == null,
      child: Scaffold(
        appBar: AppBar(title: const Text('Templates')),
        body: Stack(
          children: [
            GridView.builder(
              key: const Key('templates_grid'),
              padding: const EdgeInsets.all(16),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 0.72,
              ),
              itemCount: videoTemplates.length,
              itemBuilder: (context, i) {
                final t = videoTemplates[i];
                return GestureDetector(
                  key: Key('template_${t.id}'),
                  onTap: _busy == null ? () => _use(t) : null,
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: t.colors,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(t.emoji, style: const TextStyle(fontSize: 34)),
                        const Spacer(),
                        Text(
                          t.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${t.slots} photos or clips · '
                          '${t.seconds.toStringAsFixed(0)}s',
                          maxLines: 2,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            if (_busy != null) BusyOverlay(label: _busy!, progress: _progress),
          ],
        ),
      ),
    );
  }
}
