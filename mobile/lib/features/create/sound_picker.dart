import 'dart:async';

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
      height: MediaQuery.of(context).size.height * 0.75,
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

enum _Tab { discover, saved, mine }

class _SoundListState extends State<_SoundList> {
  late Future<List<PickedSound>> _sounds;
  final _query = TextEditingController();
  Timer? _searchSoon;
  _Tab _tab = _Tab.discover;
  VideoPlayerController? _player;
  String? _playing;

  /// Favorites changed here, by sound id (the lists aren't fetched again).
  final _saved = <String, bool>{};

  @override
  void initState() {
    super.initState();
    _sounds = _load();
  }

  Future<List<PickedSound>> _load() => context.read<FliqApi>().sounds(
    query: _query.text,
    mine: _tab == _Tab.mine,
    saved: _tab == _Tab.saved,
  );

  void _show(_Tab tab) => setState(() {
    _tab = tab;
    _sounds = _load();
  });

  void _search() {
    setState(() {});
    _searchSoon?.cancel();
    _searchSoon = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      setState(() {
        _sounds = _load();
      });
    });
  }

  @override
  void dispose() {
    _searchSoon?.cancel();
    _player?.dispose();
    _query.dispose();
    super.dispose();
  }

  bool _isSaved(PickedSound s) => _saved[s.id] ?? s.isSaved;

  Future<void> _toggleSave(PickedSound s) async {
    final now = !_isSaved(s);
    setState(() => _saved[s.id] = now);
    try {
      await context.read<FliqApi>().saveSound(s.id, saved: now);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saved[s.id] = !now);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Couldn't change your Favorites.")),
      );
    }
  }

  Future<void> _fromPhone(String from) async {
    await _stopPreview();
    if (!mounted) return;
    final sound = await uploadOwnSound(context, from: from);
    if (sound != null && mounted) Navigator.of(context).pop(sound);
  }

  Future<void> _stopPreview() async {
    final old = _player;
    _player = null;
    await old?.dispose();
    if (mounted) setState(() => _playing = null);
  }

  Future<void> _preview(PickedSound s) async {
    if (_playing == s.id) return _stopPreview();
    final old = _player;
    _player = null;
    await old?.dispose();
    setState(() => _playing = s.id);
    try {
      final p = VideoPlayerController.networkUrl(Uri.parse(s.audioUrl));
      _player = p;
      await p.initialize();
      await p.setLooping(true);
      if (_player == p && mounted) await p.play();
    } catch (_) {
      if (mounted) setState(() => _playing = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // From the phone: a song in the music folder, or a video's sound.
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: _PhoneSource(
                  key: const Key('sound_from_file'),
                  icon: Icons.library_music_outlined,
                  label: 'Music on phone',
                  onTap: () => _fromPhone('file'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _PhoneSource(
                  key: const Key('sound_from_video'),
                  icon: Icons.video_library_outlined,
                  label: "A video's sound",
                  onTap: () => _fromPhone('video'),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: TextField(
            key: const Key('sound_search'),
            controller: _query,
            onChanged: (_) => _search(),
            decoration: const InputDecoration(
              hintText: 'Search sounds',
              prefixIcon: Icon(Icons.search),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final (tab, key, label) in const [
                  (_Tab.discover, 'sounds_all', 'Discover'),
                  (_Tab.saved, 'sounds_saved', 'Favorites'),
                  (_Tab.mine, 'sounds_mine', 'My sounds'),
                ]) ...[
                  ChoiceChip(
                    key: Key(key),
                    label: Text(label),
                    selected: _tab == tab,
                    onSelected: (_) => _show(tab),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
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
                  .where((s) => _tab != _Tab.saved || _isSaved(s))
                  .toList();
              if (list.isEmpty) {
                return EmptyState(
                  icon: Icons.music_note_outlined,
                  title: switch (_tab) {
                    _Tab.mine => "You haven't uploaded a sound",
                    _Tab.saved => 'No Favorites yet',
                    _Tab.discover => 'No sounds yet',
                  },
                  message: _tab == _Tab.saved
                      ? 'Tap the bookmark on a sound to keep it here.'
                      : null,
                );
              }
              return ListView.builder(
                itemCount: list.length,
                itemBuilder: (context, i) => _row(list[i]),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _row(PickedSound s) {
    final playing = _playing == s.id;
    final chosen = widget.current?.id == s.id;
    final saved = _isSaved(s);
    final details = [
      s.artist.isEmpty ? 'Original sound' : s.artist,
      _clock(s.seconds),
      if (s.videoCount > 0)
        '${s.videoCount} video${s.videoCount == 1 ? '' : 's'}',
    ].join(' · ');
    return ListTile(
      key: Key('sound_${s.id}'),
      onTap: () => _preview(s),
      contentPadding: const EdgeInsets.only(left: 16, right: 8),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 48,
          height: 48,
          decoration: const BoxDecoration(gradient: FliqColors.brandDiagonal),
          child: Icon(
            playing ? Icons.pause : Icons.play_arrow,
            color: Colors.white,
          ),
        ),
      ),
      title: Row(
        children: [
          if (s.trending)
            const Padding(
              padding: EdgeInsets.only(right: 4),
              child: Icon(
                Icons.local_fire_department,
                size: 16,
                color: FliqColors.pink,
              ),
            ),
          Flexible(
            child: Text(
              s.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
      subtitle: Text(
        details,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: FliqColors.muted),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: Key('save_sound_${s.id}'),
            tooltip: saved ? 'Remove from Favorites' : 'Add to Favorites',
            onPressed: () => _toggleSave(s),
            icon: Icon(
              saved ? Icons.bookmark : Icons.bookmark_border,
              color: saved ? FliqColors.warning : Colors.white70,
            ),
          ),
          if (chosen)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: Icon(Icons.check_circle, color: FliqColors.magenta),
            )
          else
            FilledButton(
              key: Key('use_sound_${s.id}'),
              style: FilledButton.styleFrom(
                backgroundColor: FliqColors.magenta,
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () => Navigator.of(context).pop(s),
              child: const Text('Use'),
            ),
        ],
      ),
    );
  }
}

String _clock(int seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

class _PhoneSource extends StatelessWidget {
  const _PhoneSource({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white10,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          child: Row(
            children: [
              Icon(icon, color: FliqColors.cyan, size: 20),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
