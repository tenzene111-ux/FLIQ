import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/posts_api.dart';
import '../../core/models/video.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/video_grid.dart';
import '../feed/video_pager_screen.dart';
import 'schedule.dart';

/// Your posts waiting to go out: watch one, change its time, post it now or
/// delete it.
class ScheduledPostsScreen extends StatefulWidget {
  const ScheduledPostsScreen({super.key});

  @override
  State<ScheduledPostsScreen> createState() => _ScheduledPostsScreenState();
}

class _ScheduledPostsScreenState extends State<ScheduledPostsScreen> {
  List<FliqVideo>? _posts;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final posts = await context.read<FliqApi>().scheduledPosts();
      if (mounted) {
        setState(() {
          _posts = posts;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  /// Runs [change], says [done] (or what went wrong), then reloads the list.
  Future<void> _run(Future<void> Function(FliqApi api) change, String done) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await change(context.read<FliqApi>());
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
    if (mounted) await _load();
  }

  Future<void> _changeTime(FliqVideo v) async {
    final at = await pickScheduleTime(context, initial: v.scheduledFor);
    if (at == null || !mounted) return;
    final label = scheduleLabel(context, at);
    await _run((api) => api.reschedule(v.id, at), 'Moved to $label');
  }

  Future<void> _delete(FliqVideo v) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Delete this post?'),
        content: const Text("It hasn't gone out yet. This can't be undone."),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(d).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('scheduled_delete_confirm'),
            onPressed: () => Navigator.of(d).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    await _run((api) => api.deleteVideo(v.id), 'Deleted');
  }

  @override
  Widget build(BuildContext context) {
    final posts = _posts;
    return Scaffold(
      backgroundColor: FliqColors.background,
      appBar: AppBar(title: const Text('Scheduled posts')),
      body: _error != null && posts == null
          ? EmptyState(
              icon: Icons.wifi_off_rounded,
              title: "Couldn't load your scheduled posts",
              message: _error,
              actionLabel: 'Try again',
              onAction: _load,
            )
          : posts == null
          ? const Center(child: CircularProgressIndicator())
          : posts.isEmpty
          ? const EmptyState(
              icon: Icons.schedule_rounded,
              title: 'Nothing scheduled',
              message:
                  'Turn on "Schedule post" on the last step of posting to pick when a post goes out.',
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: posts.length,
                itemBuilder: (_, i) => _row(posts[i]),
              ),
            ),
    );
  }

  Widget _row(FliqVideo v) {
    // Cloudflare is still preparing the video, so it can't play yet.
    final preparing = v.status == 'processing';
    final at = v.scheduledFor;
    return ListTile(
      key: Key('scheduled_${v.id}'),
      onTap: preparing ? null : () => openVideoPager(context, [v], 0),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(width: 42, height: 56, child: VideoCover(video: v)),
      ),
      title: Text(
        v.caption.isEmpty ? (v.isPhoto ? 'Photos' : 'Video') : v.caption,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          if (at != null) scheduleLabel(context, at),
          if (preparing) 'preparing',
        ].join(' · '),
        style: const TextStyle(color: FliqColors.muted, fontSize: 12),
      ),
      trailing: PopupMenuButton<String>(
        key: Key('scheduled_menu_${v.id}'),
        onSelected: (pick) => switch (pick) {
          'time' => _changeTime(v),
          'now' => _run((api) => api.postScheduledNow(v.id), 'Posted to FLIQ!'),
          _ => _delete(v),
        },
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'time', child: Text('Change time')),
          PopupMenuItem(value: 'now', child: Text('Post now')),
          PopupMenuItem(value: 'delete', child: Text('Delete')),
        ],
      ),
    );
  }
}
