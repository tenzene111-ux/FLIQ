import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/video.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/video_grid.dart';
import '../feed/video_pager_screen.dart';

/// A grid of posts under a title: a hashtag's or a category's videos.
class VideoListScreen extends StatefulWidget {
  const VideoListScreen({super.key, required this.title, required this.load});

  final String title;
  final Future<List<FliqVideo>> Function(FliqApi api) load;

  @override
  State<VideoListScreen> createState() => _VideoListScreenState();
}

class _VideoListScreenState extends State<VideoListScreen> {
  List<FliqVideo>? _videos;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final videos = await widget.load(context.read<FliqApi>());
      if (mounted) setState(() => _videos = videos);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final videos = _videos;
    return Scaffold(
      backgroundColor: FliqColors.background,
      appBar: AppBar(title: Text(widget.title)),
      body: _error != null && videos == null
          ? EmptyState(
              icon: Icons.wifi_off_rounded,
              title: "Couldn't load this",
              message: _error,
              actionLabel: 'Try again',
              onAction: _load,
            )
          : videos == null
          ? const Center(child: CircularProgressIndicator())
          : videos.isEmpty
          ? const EmptyState(
              icon: Icons.video_library_outlined,
              title: 'No posts yet',
            )
          : CustomScrollView(
              slivers: [
                SliverVideoGrid(
                  videos: videos,
                  onOpen: (i) => openVideoPager(context, videos, i),
                ),
              ],
            ),
    );
  }
}
