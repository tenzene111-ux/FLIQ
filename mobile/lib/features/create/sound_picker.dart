import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../core/data/fliq_api.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import 'create_tools.dart';
import 'edit_draft.dart';
import 'sound_upload.dart';

/// Opens the sound library; returns the picked sound, or null.
Future<PickedSound?> pickSound(BuildContext context, {PickedSound? current}) {
  return showFliqSheet<PickedSound>(
    context,
    title: 'Add sound',
    builder: (_) => SizedBox(
      height: MediaQuery.of(context).size.height * 0.6,
      child: _SoundList(current: current),
    ),
  );
}

class _SoundList extends StatefulWidget {
  const _SoundList({this.current});
  final PickedSound? current;

  @override
  State<_SoundList> createState() => _SoundListState();
}

class _SoundListState extends State<_SoundList> {
  late Future<List<PickedSound>> _sounds;
  final _query = TextEditingController();
  bool _mine = false;
  VideoPlayerController? _player;
  String? _playing;

  @override
  void initState() {
    super.initState();
    _sounds = context.read<FliqApi>().sounds();
  }

  void _show({required bool mine}) => setState(() {
    _mine = mine;
    _sounds = context.read<FliqApi>().sounds(mine: mine);
  });

  @override
  void dispose() {
    _player?.dispose();
    _query.dispose();
    super.dispose();
  }

  Future<void> _preview(PickedSound s) async {
    final old = _player;
    _player = null;
    await old?.dispose();
    if (_playing == s.id) {
      setState(() => _playing = null);
      return;
    }
    setState(() => _playing = s.id);
    try {
      final p = VideoPlayerController.networkUrl(Uri.parse(s.audioUrl));
      _player = p;
      await p.initialize();
      if (_player == p && mounted) await p.play();
    } catch (_) {
      if (mounted) setState(() => _playing = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      ChoiceChip(
                        key: const Key('sounds_all'),
                        label: const Text('Discover'),
                        selected: !_mine,
                        onSelected: (_) => _show(mine: false),
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        key: const Key('sounds_mine'),
                        label: const Text('My sounds'),
                        selected: _mine,
                        onSelected: (_) => _show(mine: true),
                      ),
                    ],
                  ),
                ),
              ),
              UploadSoundButton(
                onUploaded: (sound) {
                  if (mounted) Navigator.of(context).pop(sound);
                },
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            key: const Key('sound_search'),
            controller: _query,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              hintText: 'Search sounds',
              prefixIcon: Icon(Icons.search),
            ),
          ),
        ),
        Expanded(
          child: FutureBuilder<List<PickedSound>>(
            future: _sounds,
            builder: (context, snap) {
              if (snap.hasError) {
                return const EmptyState(
                  icon: Icons.music_off_outlined,
                  title: "Couldn't load sounds",
                );
              }
              if (!snap.hasData) return const SkeletonList(rows: 6);
              final q = _query.text.trim().toLowerCase();
              final list = snap.data!
                  .where((s) => q.isEmpty || s.label.toLowerCase().contains(q))
                  .toList();
              if (list.isEmpty) {
                return EmptyState(
                  icon: Icons.music_note_outlined,
                  title: _mine
                      ? "You haven't uploaded a sound"
                      : 'No sounds yet',
                );
              }
              return ListView.builder(
                itemCount: list.length,
                itemBuilder: (context, i) {
                  final s = list[i];
                  final playing = _playing == s.id;
                  final chosen = widget.current?.id == s.id;
                  return ListTile(
                    key: Key('sound_${s.id}'),
                    onTap: () => _preview(s),
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        width: 48,
                        height: 48,
                        decoration: const BoxDecoration(
                          gradient: FliqColors.brandDiagonal,
                        ),
                        child: Icon(
                          playing ? Icons.pause : Icons.play_arrow,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    title: Text(
                      s.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      '${s.artist.isEmpty ? 'Original sound' : s.artist} · ${s.seconds}s',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: FliqColors.muted),
                    ),
                    trailing: chosen
                        ? const Icon(
                            Icons.check_circle,
                            color: FliqColors.magenta,
                          )
                        : FilledButton(
                            key: Key('use_sound_${s.id}'),
                            style: FilledButton.styleFrom(
                              backgroundColor: FliqColors.magenta,
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () => Navigator.of(context).pop(s),
                            child: const Text('Use'),
                          ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
