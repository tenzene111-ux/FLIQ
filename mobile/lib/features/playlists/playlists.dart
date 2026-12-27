import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/posts_api.dart';
import '../../core/models/playlist.dart';
import '../../core/models/video.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/format.dart';
import '../feed/video_grid.dart';
import '../feed/video_pager_screen.dart';

// Creators' playlists, like TikTok's: a row on the profile, a screen for each
// one, and "Add to playlist" in your own video's menu.

String _count(int n) => '$n ${n == 1 ? 'video' : 'videos'}';

void _say(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

Future<String?> _askName(BuildContext context, {String? current}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(current: current),
    );

class _NameDialog extends StatefulWidget {
  const _NameDialog({this.current});
  final String? current;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done() {
    final name = _name.text.trim();
    if (name.isNotEmpty) Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.current == null ? 'New playlist' : 'Rename playlist'),
    content: TextField(
      key: const Key('playlist_name'),
      controller: _name,
      autofocus: true,
      maxLength: 30,
      onSubmitted: (_) => _done(),
      decoration: const InputDecoration(hintText: 'e.g. Cooking tips'),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      TextButton(
        key: const Key('playlist_name_done'),
        onPressed: _done,
        child: Text(widget.current == null ? 'Next' : 'Save'),
      ),
    ],
  );
}

/// The playlists on a profile, above its videos. Your own profile also gets
/// a button to make one. Hidden when there's nothing to show.
class ProfilePlaylists extends StatefulWidget {
  const ProfilePlaylists({
    super.key,
    required this.username,
    required this.isOwn,
    this.version = 0,
  });
  final String username;
  final bool isOwn;

  /// Goes up when the profile reloads, so the playlists reload with it.
  final int version;

  @override
  State<ProfilePlaylists> createState() => _ProfilePlaylistsState();
}

class _ProfilePlaylistsState extends State<ProfilePlaylists> {
  List<Playlist>? _playlists;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ProfilePlaylists old) {
    super.didUpdateWidget(old);
    if (old.version != widget.version || old.username != widget.username) {
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final list = await context.read<FliqApi>().playlistsOf(widget.username);
      if (mounted) setState(() => _playlists = list);
    } on ApiException {
      // Not worth an error on a profile: just leave the row out.
    }
  }

  Future<void> _new() async {
    await createPlaylist(context, widget.username);
    if (mounted) await _load();
  }

  Future<void> _open(Playlist p) async {
    await openPlaylist(context, p.id);
    if (mounted && widget.isOwn) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final list = _playlists;
    if (list == null || (list.isEmpty && !widget.isOwn)) {
      return const SizedBox.shrink();
    }
    return SizedBox(
      key: const Key('profile_playlists'),
      height: 56,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        children: [
          if (widget.isOwn)
            _chip(
              key: const Key('playlist_new'),
              icon: Icons.add_rounded,
              label: list.isEmpty ? 'Sort videos into playlists' : 'Playlist',
              onTap: _new,
            ),
          for (final p in list)
            _chip(
              key: Key('playlist_${p.id}'),
              icon: Icons.playlist_play_rounded,
              label: '${p.name} · ${p.videoCount}',
              onTap: () => _open(p),
            ),
        ],
      ),
    );
  }

  Widget _chip({
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: ActionChip(
      key: key,
      avatar: Icon(icon, size: 18, color: Colors.white),
      label: Text(label),
      backgroundColor: FliqColors.surface2,
      side: const BorderSide(color: FliqColors.border),
      onPressed: onTap,
    ),
  );
}

/// Asks for a name, then which videos go in, and makes the playlist.
Future<void> createPlaylist(BuildContext context, String username) async {
  final name = await _askName(context);
  if (name == null || !context.mounted) return;
  final ids = await Navigator.of(context).push<List<String>>(
    MaterialPageRoute(
      builder: (_) => PickPlaylistVideosScreen(username: username, title: name),
    ),
  );
  if (ids == null || !context.mounted) return;
  try {
    await context.read<FliqApi>().createPlaylist(name, ids);
    if (context.mounted) _say(context, 'Playlist created');
  } on ApiException catch (e) {
    if (context.mounted) _say(context, e.message);
  }
}

/// Tick your videos in the order they should play.
class PickPlaylistVideosScreen extends StatefulWidget {
  const PickPlaylistVideosScreen({
    super.key,
    required this.username,
    required this.title,
    this.selected = const [],
  });
  final String username;
  final String title;

  /// Videos already in the playlist, in order.
  final List<String> selected;

  @override
  State<PickPlaylistVideosScreen> createState() =>
      _PickPlaylistVideosScreenState();
}

class _PickPlaylistVideosScreenState extends State<PickPlaylistVideosScreen> {
  List<FliqVideo>? _videos;
  String? _error;
  late final List<String> _picked = List.of(widget.selected);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final v = await context.read<FliqApi>().profileVideos(widget.username);
      if (mounted) setState(() => _videos = v);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _toggle(String id) => setState(
    () => _picked.contains(id) ? _picked.remove(id) : _picked.add(id),
  );

  @override
  Widget build(BuildContext context) {
    final videos = _videos;
    return Scaffold(
      backgroundColor: FliqColors.background,
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          TextButton(
            key: const Key('playlist_pick_done'),
            onPressed: videos == null
                ? null
                : () => Navigator.of(context).pop(_picked),
            child: Text(_picked.isEmpty ? 'Done' : 'Done (${_picked.length})'),
          ),
        ],
      ),
      body: _error != null
          ? EmptyState(
              icon: Icons.wifi_off_rounded,
              title: "Couldn't load your videos",
              message: _error,
            )
          : videos == null
          ? const Center(child: CircularProgressIndicator())
          : videos.isEmpty
          ? const EmptyState(
              icon: Icons.video_library_outlined,
              title: 'No videos yet',
              message: 'Post something first, then add it to a playlist.',
            )
          : GridView.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                childAspectRatio: 3 / 4,
                crossAxisSpacing: 2,
                mainAxisSpacing: 2,
              ),
              itemCount: videos.length,
              itemBuilder: (_, i) {
                final v = videos[i];
                final at = _picked.indexOf(v.id);
                return Stack(
                  key: Key('pick_${v.id}'),
                  fit: StackFit.expand,
                  children: [
                    VideoThumb(video: v, onTap: () => _toggle(v.id)),
                    Positioned(
                      right: 6,
                      top: 6,
                      child: IgnorePointer(
                        child: Container(
                          width: 24,
                          height: 24,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: at < 0 ? Colors.black38 : FliqColors.magenta,
                            border: Border.all(color: Colors.white, width: 1.5),
                          ),
                          child: at < 0
                              ? null
                              : Text(
                                  '${at + 1}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
    );
  }
}

Future<void> openPlaylist(
  BuildContext context,
  String id, {
  String? playingId,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => PlaylistScreen(playlistId: id, playingId: playingId),
  ),
);

/// One playlist: its videos in order. Yours can be renamed, reordered (drag),
/// added to and deleted.
class PlaylistScreen extends StatefulWidget {
  const PlaylistScreen({super.key, required this.playlistId, this.playingId});
  final String playlistId;

  /// The video it was opened from, marked in the list.
  final String? playingId;

  @override
  State<PlaylistScreen> createState() => _PlaylistScreenState();
}

class _PlaylistScreenState extends State<PlaylistScreen> {
  Playlist? _playlist;
  List<FliqVideo> _videos = const [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final page = await context.read<FliqApi>().playlist(widget.playlistId);
      if (!mounted) return;
      setState(() {
        _playlist = page.playlist;
        _videos = page.videos;
        _error = null;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  /// Saves a change, then shows the playlist as the server has it.
  Future<void> _save({String? name, List<String>? videoIds}) async {
    try {
      await context.read<FliqApi>().updatePlaylist(
        widget.playlistId,
        name: name,
        videoIds: videoIds,
      );
    } on ApiException catch (e) {
      if (mounted) _say(context, e.message);
    }
    if (mounted) await _load();
  }

  Future<void> _rename() async {
    final name = await _askName(context, current: _playlist!.name);
    if (name != null && mounted) await _save(name: name);
  }

  Future<void> _pick() async {
    final p = _playlist!;
    final ids = await Navigator.of(context).push<List<String>>(
      MaterialPageRoute(
        builder: (_) => PickPlaylistVideosScreen(
          username: p.user!.username,
          title: p.name,
          selected: [for (final v in _videos) v.id],
        ),
      ),
    );
    if (ids != null && mounted) await _save(videoIds: ids);
  }

  void _reorder(int from, int to) {
    final next = List.of(_videos);
    next.insert(to > from ? to - 1 : to, next.removeAt(from));
    setState(() => _videos = next);
    _save(videoIds: [for (final v in next) v.id]);
  }

  void _remove(FliqVideo v) {
    final next = [
      for (final x in _videos)
        if (x.id != v.id) x,
    ];
    setState(() => _videos = next);
    _save(videoIds: [for (final x in next) x.id]);
  }

  Future<void> _delete() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Delete "${_playlist!.name}"?'),
        content: const Text('The videos stay on your profile.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(d).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('playlist_delete_confirm'),
            onPressed: () => Navigator.of(d).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    try {
      await context.read<FliqApi>().deletePlaylist(widget.playlistId);
      if (mounted) Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (mounted) _say(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _playlist;
    final own = p?.isOwn ?? false;
    return Scaffold(
      backgroundColor: FliqColors.background,
      appBar: AppBar(
        title: Text(p?.name ?? 'Playlist'),
        actions: [
          if (own) ...[
            IconButton(
              key: const Key('playlist_add'),
              tooltip: 'Add or remove videos',
              onPressed: _pick,
              icon: const Icon(Icons.playlist_add_rounded),
            ),
            PopupMenuButton<String>(
              key: const Key('playlist_menu'),
              onSelected: (pick) => pick == 'rename' ? _rename() : _delete(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'rename', child: Text('Rename')),
                PopupMenuItem(value: 'delete', child: Text('Delete playlist')),
              ],
            ),
          ],
        ],
      ),
      body: p == null
          ? (_error == null
                ? const Center(child: CircularProgressIndicator())
                : EmptyState(
                    icon: Icons.playlist_play_rounded,
                    title: "Couldn't open this playlist",
                    message: _error,
                  ))
          : _videos.isEmpty
          ? EmptyState(
              icon: Icons.playlist_add_rounded,
              title: 'No videos here yet',
              actionLabel: own ? 'Add videos' : null,
              onAction: own ? _pick : null,
            )
          : Column(
              children: [
                _header(p),
                Expanded(
                  child: own
                      ? ReorderableListView.builder(
                          itemCount: _videos.length,
                          onReorder: _reorder,
                          buildDefaultDragHandles: false,
                          itemBuilder: (_, i) => _row(i, own: true),
                        )
                      : ListView.builder(
                          itemCount: _videos.length,
                          itemBuilder: (_, i) => _row(i),
                        ),
                ),
              ],
            ),
    );
  }

  Widget _header(Playlist p) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
    child: Row(
      children: [
        Expanded(
          child: Text(
            [
              if (p.user != null) '@${p.user!.username}',
              _count(_videos.length),
            ].join(' · '),
            style: const TextStyle(color: FliqColors.muted, fontSize: 13),
          ),
        ),
        FilledButton.icon(
          key: const Key('playlist_play'),
          onPressed: () => openVideoPager(context, _videos, 0),
          icon: const Icon(Icons.play_arrow_rounded),
          label: const Text('Play all'),
        ),
      ],
    ),
  );

  Widget _row(int i, {bool own = false}) {
    final v = _videos[i];
    final playing = v.id == widget.playingId;
    return ListTile(
      key: Key('playlist_video_${v.id}'),
      onTap: () => openVideoPager(context, _videos, i),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(width: 42, height: 56, child: VideoCover(video: v)),
      ),
      title: Text(
        v.caption.isEmpty ? 'Video ${i + 1}' : v.caption,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 14,
          color: playing ? FliqColors.magenta : Colors.white,
        ),
      ),
      subtitle: Text(
        playing ? 'Playing' : '${formatCount(v.views)} views',
        style: const TextStyle(color: FliqColors.muted, fontSize: 12),
      ),
      trailing: own
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  key: Key('playlist_remove_${v.id}'),
                  tooltip: 'Remove from playlist',
                  onPressed: () => _remove(v),
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
                ReorderableDragStartListener(
                  index: i,
                  child: const Padding(
                    padding: EdgeInsets.all(8),
                    child: Icon(Icons.drag_handle_rounded),
                  ),
                ),
              ],
            )
          : null,
    );
  }
}

/// "Add to playlist" for one of your own videos. Returns true if it moved.
Future<bool> showAddToPlaylist(BuildContext context, FliqVideo video) async {
  final api = context.read<FliqApi>();
  final List<Playlist> lists;
  try {
    lists = await api.playlistsOf(video.user.username);
  } on ApiException catch (e) {
    if (context.mounted) _say(context, e.message);
    return false;
  }
  if (!context.mounted) return false;
  final current = video.playlist?.id;
  final pick = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheet).height * 0.7,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Add to playlist',
                textAlign: TextAlign.center,
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
              ),
            ),
            for (final p in lists)
              ListTile(
                key: Key('add_playlist_${p.id}'),
                leading: const Icon(Icons.playlist_play_rounded),
                title: Text(p.name),
                subtitle: Text(_count(p.videoCount)),
                trailing: p.id == current
                    ? const Icon(Icons.check_rounded, color: FliqColors.magenta)
                    : null,
                onTap: () => Navigator.of(sheet).pop(p.id),
              ),
            if (current != null)
              ListTile(
                key: const Key('add_playlist_none'),
                leading: const Icon(Icons.playlist_remove_rounded),
                title: const Text('Remove from playlist'),
                onTap: () => Navigator.of(sheet).pop(''),
              ),
            ListTile(
              key: const Key('add_playlist_new'),
              leading: const Icon(Icons.add_rounded),
              title: const Text('New playlist'),
              onTap: () => Navigator.of(sheet).pop('new'),
            ),
          ],
        ),
      ),
    ),
  );
  if (pick == null || pick == current || !context.mounted) return false;
  try {
    if (pick.isEmpty) {
      await api.moveToPlaylist(video.id, null);
      video.playlist = null;
      if (context.mounted) _say(context, 'Removed from the playlist');
      return true;
    }
    final Playlist target;
    if (pick == 'new') {
      final name = await _askName(context);
      if (name == null) return false;
      target = await api.createPlaylist(name, [video.id]);
    } else {
      target = lists.firstWhere((p) => p.id == pick);
      await api.moveToPlaylist(video.id, target.id);
    }
    video.playlist = (id: target.id, name: target.name);
    if (context.mounted) _say(context, 'Added to ${target.name}');
    return true;
  } on ApiException catch (e) {
    if (context.mounted) _say(context, e.message);
    return false;
  }
}
