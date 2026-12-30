import 'package:flutter/material.dart';

import '../../core/models/video.dart';
import 'format.dart';

/// A post's cover, or a colour card with its caption when there's no cover.
class VideoCover extends StatelessWidget {
  const VideoCover({super.key, required this.video});

  final FliqVideo video;

  @override
  Widget build(BuildContext context) {
    final v = video;
    final thumb = v.thumbnailUrl ?? (v.photos.isEmpty ? null : v.photos.first);
    final colors = paletteFor(v.id);
    final placeholder = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            colors[0].withValues(alpha: 0.55),
            colors[1].withValues(alpha: 0.35),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Text(
          v.caption,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
      ),
    );
    // Data-URL covers (SVG placeholders on the website) can't be drawn here,
    // so those fall back to the colour card too.
    return thumb == null || thumb.startsWith('data:')
        ? placeholder
        : Image.network(
            thumb,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => placeholder,
          );
  }
}

/// One post in a grid: its cover, and the view count in the corner.
class VideoThumb extends StatelessWidget {
  const VideoThumb({
    super.key,
    required this.video,
    required this.onTap,
    this.showPinned = false,
    this.inset = 0,
  });

  /// Keeps the labels out of rounded corners.
  final double inset;

  final FliqVideo video;
  final VoidCallback onTap;

  /// Marks pinned posts (on profiles).
  final bool showPinned;

  @override
  Widget build(BuildContext context) {
    final v = video;
    return GestureDetector(
      onTap: onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          VideoCover(video: v),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.center,
                end: Alignment.bottomCenter,
                colors: [Colors.transparent, Color(0x99000000)],
              ),
            ),
          ),
          if (showPinned && v.isPinned)
            Positioned(
              left: 6 + inset,
              top: 6 + inset,
              child: Container(
                key: Key('pinned_${v.id}'),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text(
                  'Pinned',
                  style: TextStyle(
                    color: Colors.black,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          Positioned(
            left: 6 + inset,
            bottom: 4 + inset,
            child: Row(
              children: [
                Icon(
                  v.isPhoto
                      ? Icons.photo_library_outlined
                      : Icons.play_arrow_outlined,
                  size: 16,
                  color: Colors.white,
                ),
                const SizedBox(width: 2),
                Text(
                  formatCount(v.views),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A three-across grid of posts, as on profiles and Discover pages.
class SliverVideoGrid extends StatelessWidget {
  const SliverVideoGrid({
    super.key,
    required this.videos,
    required this.onOpen,
    this.showPinned = false,
    this.glass = false,
  });

  final List<FliqVideo> videos;
  final void Function(int index) onOpen;
  final bool showPinned;

  /// Rounded tiles with a light rim and space between them (profiles).
  final bool glass;

  @override
  Widget build(BuildContext context) => SliverGrid.builder(
    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 3,
      childAspectRatio: glass ? 0.68 : 3 / 4,
      crossAxisSpacing: glass ? 6 : 2,
      mainAxisSpacing: glass ? 8 : 2,
    ),
    itemCount: videos.length,
    itemBuilder: (_, i) {
      final thumb = VideoThumb(
        video: videos[i],
        showPinned: showPinned,
        inset: glass ? 7 : 0,
        onTap: () => onOpen(i),
      );
      if (!glass) return thumb;
      final radius = BorderRadius.circular(24);
      return DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: Colors.white38),
        ),
        child: ClipRRect(borderRadius: radius, child: thumb),
      );
    },
  );
}
