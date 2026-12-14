import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/story.dart';
import '../../core/ui/fliq_theme.dart';
import '../feed/format.dart';
import 'story_create_screen.dart';
import 'story_viewer.dart';

/// Picks a picture or video for a new story.
typedef PickStoryMedia = Future<XFile?> Function();

Future<XFile?> _pickMedia() => ImagePicker().pickMedia();

/// The row of story circles, as at the top of the website's inbox: yours
/// first (tap + to add one), then people you follow, unseen first.
class StoryTray extends StatefulWidget {
  const StoryTray({super.key, this.pickMedia = _pickMedia});

  final PickStoryMedia pickMedia;

  @override
  State<StoryTray> createState() => StoryTrayState();
}

class StoryTrayState extends State<StoryTray> {
  List<StoryGroup>? _groups;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    try {
      final groups = await context.read<FliqApi>().storyFeed();
      if (mounted) setState(() => _groups = groups);
    } catch (_) {
      if (mounted) setState(() => _groups ??= []);
    }
  }

  Future<void> _create() async {
    final XFile? file;
    try {
      file = await widget.pickMedia();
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
      return;
    }
    if (file == null || !mounted) return;
    final posted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => StoryCreateScreen(file: file!)),
    );
    if (posted == true && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Story posted')));
      await reload();
    }
  }

  Future<void> _open(List<StoryGroup> groups, int index) async {
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: true,
        pageBuilder: (_, _, _) => StoryViewer(groups: groups, initial: index),
        transitionsBuilder: (_, a, _, child) =>
            FadeTransition(opacity: a, child: child),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final me = context.watch<AuthState>().user;
    final groups = _groups ?? const <StoryGroup>[];
    if (me == null) return const SizedBox();
    final mine = groups.indexWhere((g) => g.user.id == me.id);
    final others = [
      for (var i = 0; i < groups.length; i++)
        if (i != mine) i,
    ];
    return SizedBox(
      height: 104,
      child: ListView(
        key: const Key('story_tray'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        children: [
          _Bubble(
            key: const Key('story_mine'),
            name: 'Your story',
            avatarUrl: me.avatarUrl,
            avatarName: me.displayName,
            ring: mine >= 0
                ? (groups[mine].viewed ? _Ring.seen : _Ring.fresh)
                : _Ring.none,
            showAdd: true,
            onTap: mine >= 0 ? () => _open(groups, mine) : _create,
            onAdd: _create,
          ),
          for (final i in others)
            _Bubble(
              key: Key('story_${groups[i].user.username}'),
              name: groups[i].user.username,
              avatarUrl: groups[i].user.avatarUrl,
              avatarName: groups[i].user.displayName,
              ring: groups[i].viewed ? _Ring.seen : _Ring.fresh,
              onTap: () => _open(groups, i),
            ),
        ],
      ),
    );
  }
}

enum _Ring { none, fresh, seen }

class _Bubble extends StatelessWidget {
  const _Bubble({
    super.key,
    required this.name,
    required this.avatarUrl,
    required this.avatarName,
    required this.ring,
    required this.onTap,
    this.showAdd = false,
    this.onAdd,
  });

  final String name;
  final String? avatarUrl;
  final String avatarName;
  final _Ring ring;
  final VoidCallback onTap;
  final bool showAdd;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 76,
        child: Column(
          children: [
            const SizedBox(height: 8),
            Stack(
              children: [
                Container(
                  width: 66,
                  height: 66,
                  padding: const EdgeInsets.all(2.5),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: ring == _Ring.fresh
                        ? FliqColors.brandDiagonal
                        : null,
                    border: ring == _Ring.seen
                        ? Border.all(color: Colors.white24, width: 2)
                        : null,
                  ),
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: FliqColors.background,
                    ),
                    child: Avatar(url: avatarUrl, name: avatarName, size: 56),
                  ),
                ),
                if (showAdd)
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: GestureDetector(
                      key: const Key('story_add'),
                      onTap: onAdd,
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: FliqColors.brandGradient,
                          border: Border.all(
                            color: FliqColors.background,
                            width: 2,
                          ),
                        ),
                        child: const Icon(
                          Icons.add,
                          size: 13,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5, color: FliqColors.muted),
            ),
          ],
        ),
      ),
    );
  }
}
