import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/portals_api.dart';
import '../../core/models/portal.dart';
import '../../core/networking/api_exception.dart';
import 'portal_card.dart';
import 'portal_nav.dart';

/// The portal cards a creator put on this video ("Next: join my LIVE").
/// Asked for only once the video has been on screen for a moment, and
/// remembered, so scrolling the feed stays as quick as before.
class VideoPortals extends StatefulWidget {
  const VideoPortals({super.key, required this.videoId, required this.active});
  final String videoId;
  final bool active;

  /// Cards already fetched in this session, by video.
  static final _cache = <String, List<PortalCardData>>{};

  @override
  State<VideoPortals> createState() => _VideoPortalsState();
}

class _VideoPortalsState extends State<VideoPortals> {
  Timer? _wait;
  List<PortalCardData>? _cards;

  @override
  void initState() {
    super.initState();
    _cards = VideoPortals._cache[widget.videoId];
    _schedule();
  }

  @override
  void didUpdateWidget(VideoPortals old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active || old.videoId != widget.videoId) {
      _schedule();
    }
  }

  void _schedule() {
    _wait?.cancel();
    if (!widget.active || _cards != null) return;
    _wait = Timer(const Duration(milliseconds: 1200), _load);
  }

  Future<void> _load() async {
    try {
      final cards = await context.read<FliqApi>().portalsOnVideo(
        widget.videoId,
      );
      VideoPortals._cache[widget.videoId] = cards;
      if (mounted) setState(() => _cards = cards);
    } on ApiException {
      VideoPortals._cache[widget.videoId] = const [];
    }
  }

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cards = _cards;
    if (cards == null || cards.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        key: const Key('video_portals'),
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final c in cards)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 290),
                child: PortalCard(
                  portal: c,
                  compact: true,
                  onTap: () => goThroughPortal(
                    context,
                    c.code,
                    fromKind: 'video',
                    fromId: widget.videoId,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
