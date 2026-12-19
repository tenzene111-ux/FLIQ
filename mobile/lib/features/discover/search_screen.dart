import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/discover.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/format.dart';
import '../feed/video_grid.dart';
import '../feed/video_pager_screen.dart';
import '../profile/profile_screen.dart';
import '../sounds/sound_screen.dart';
import '../memory/memory_screen.dart';
import 'discover_screen.dart' show HashtagTile;
import 'video_list_screen.dart';

/// Search people, sounds, hashtags and videos, as on the website's search page.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _query = TextEditingController();
  Timer? _debounce;
  SearchResults? _results;
  String? _error;
  bool _loading = false;
  int _seq = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _changed(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _run);
  }

  Future<void> _run() async {
    final q = _query.text.trim();
    final seq = ++_seq;
    if (q.isEmpty) {
      setState(() {
        _results = null;
        _loading = false;
      });
      return;
    }
    setState(() => _loading = true);
    try {
      final results = await context.read<FliqApi>().search(q);
      if (!mounted || seq != _seq) return;
      setState(() {
        _results = results;
        _error = null;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (mounted && seq == _seq) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    }
  }

  void _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final r = _results;
    return Scaffold(
      backgroundColor: FliqColors.background,
      appBar: AppBar(
        titleSpacing: 0,
        actions: [
          IconButton(
            key: const Key('search_memory'),
            tooltip: 'Search your memory',
            icon: const Icon(Icons.manage_search),
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const MemoryScreen())),
          ),
        ],
        title: Padding(
          padding: const EdgeInsets.only(right: 4),
          child: TextField(
            key: const Key('search_field'),
            controller: _query,
            autofocus: true,
            textInputAction: TextInputAction.search,
            onChanged: _changed,
            onSubmitted: (_) => _run(),
            decoration: const InputDecoration(
              hintText: 'Search creators, hashtags or videos',
              prefixIcon: Icon(Icons.search, color: FliqColors.muted2),
              isDense: true,
              contentPadding: EdgeInsets.symmetric(vertical: 12),
            ),
          ),
        ),
      ),
      body: _loading && r == null
          ? const Center(child: CircularProgressIndicator())
          : _error != null && r == null
          ? EmptyState(icon: Icons.wifi_off_rounded, title: _error!)
          : r == null
          ? const EmptyState(
              icon: Icons.search_rounded,
              title: 'Find people, sounds and videos',
              message:
                  'Try a name, a song, a #hashtag or a word from a caption.',
            )
          : r.isEmpty
          ? const EmptyState(
              icon: Icons.search_off_rounded,
              title: 'No results',
              message: 'Try another word.',
            )
          : CustomScrollView(
              slivers: [
                if (r.users.isNotEmpty) ...[
                  const _Heading('People'),
                  SliverList.builder(
                    itemCount: r.users.length > 6 ? 6 : r.users.length,
                    itemBuilder: (_, i) {
                      final c = r.users[i];
                      return ListTile(
                        onTap: () =>
                            _push(ProfileScreen(username: c.user.username)),
                        leading: Avatar(
                          url: c.user.avatarUrl,
                          name: c.user.displayName,
                          size: 44,
                          verified: c.user.isVerified,
                        ),
                        title: Text(
                          c.user.displayName,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '@${c.user.username} · ${formatCount(c.followerCount)} followers',
                          style: const TextStyle(color: FliqColors.muted2),
                        ),
                      );
                    },
                  ),
                ],
                if (r.sounds.isNotEmpty) ...[
                  const _Heading('Sounds'),
                  SliverList.builder(
                    itemCount: r.sounds.length > 4 ? 4 : r.sounds.length,
                    itemBuilder: (_, i) {
                      final s = r.sounds[i];
                      return ListTile(
                        key: Key('sound_${s.id}'),
                        onTap: () => _push(SoundScreen(soundId: s.id)),
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 44,
                            height: 44,
                            child: s.coverUrl == null || s.coverUrl!.isEmpty
                                ? const ColoredBox(
                                    color: FliqColors.surface2,
                                    child: Icon(Icons.music_note_rounded),
                                  )
                                : Image.network(
                                    s.coverUrl!,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) =>
                                        const Icon(Icons.music_note_rounded),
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
                          [
                            if (s.artist.isNotEmpty) s.artist,
                            '${formatCount(s.videoCount)} videos',
                          ].join(' · '),
                          style: const TextStyle(color: FliqColors.muted2),
                        ),
                      );
                    },
                  ),
                ],
                if (r.hashtags.isNotEmpty) ...[
                  const _Heading('Hashtags'),
                  SliverList.builder(
                    itemCount: r.hashtags.length > 5 ? 5 : r.hashtags.length,
                    itemBuilder: (_, i) {
                      final h = r.hashtags[i];
                      return HashtagTile(
                        hashtag: h,
                        onTap: () => _push(
                          VideoListScreen(
                            title: '#${h.tag}',
                            load: (api) => api.hashtagVideos(h.tag),
                          ),
                        ),
                      );
                    },
                  ),
                ],
                if (r.videos.isNotEmpty) ...[
                  const _Heading('Videos'),
                  SliverVideoGrid(
                    videos: r.videos,
                    onOpen: (i) => openVideoPager(context, r.videos, i),
                  ),
                ],
                const SliverToBoxAdapter(child: SizedBox(height: 24)),
              ],
            ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
      child: Text(
        text,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
  );
}
