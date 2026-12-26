import 'package:flutter/material.dart';

import '../../core/models/video.dart';
import 'video_page.dart';

/// Opens a full-screen, swipeable player starting at [initial].
Future<void> openVideoPager(
  BuildContext context,
  List<FliqVideo> videos,
  int initial,
) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
      ),
      body: VideoPager(videos: videos, initial: initial),
    ),
  ),
);

/// Swipe up and down through [videos], starting at [initial].
class VideoPager extends StatefulWidget {
  const VideoPager({super.key, required this.videos, required this.initial});
  final List<FliqVideo> videos;
  final int initial;

  @override
  State<VideoPager> createState() => _VideoPagerState();
}

class _VideoPagerState extends State<VideoPager> {
  late final _controller = PageController(initialPage: widget.initial);
  late int _index = widget.initial;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Auto scroll: on to the next video. False on the last one.
  bool _next() {
    if (!_controller.hasClients || _index + 1 >= widget.videos.length) {
      return false;
    }
    _controller.nextPage(
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
    return true;
  }

  @override
  Widget build(BuildContext context) => PageView.builder(
    controller: _controller,
    scrollDirection: Axis.vertical,
    itemCount: widget.videos.length,
    onPageChanged: (i) => setState(() => _index = i),
    itemBuilder: (_, i) => VideoPage(
      video: widget.videos[i],
      isActive: i == _index,
      preload: i == _index + 1,
      onFinished: _next,
    ),
  );
}
