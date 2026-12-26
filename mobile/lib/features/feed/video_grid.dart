import 'package:flutter/material.dart';

import '../../core/models/video.dart';
import 'format.dart';

/// One post in a grid: its cover, or a colour card with the caption when
/// there's no cover yet, and the view count in the corner.
class VideoThumb extends StatelessWidget {
  const VideoThumb({super.key, required this.video, required this.onTap});

  final FliqVideo video;
  final VoidCallback onTap;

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
    return GestureDetector(
      onTap: onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Data-URL covers (SVG placeholders on the website) can't be
          // drawn here, so those fall back to the colour card too.
          thumb == null || thumb.startsWith('data:')
              ? placeholder
              : Image.network(
                  thumb,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => placeholder,
                ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.center,
                end: Alignment.bottomCenter,
                colors: [Colors.transparent, Color(0x99000000)],
              ),
            ),
          ),
          Positioned(
            left: 6,
            bottom: 4,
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
  });

  final List<FliqVideo> videos;
  final void Function(int index) onOpen;

  @override
  Widget build(BuildContext context) => SliverGrid.builder(
    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 3,
      childAspectRatio: 3 / 4,
      crossAxisSpacing: 2,
      mainAxisSpacing: 2,
    ),
    itemCount: videos.length,
    itemBuilder: (_, i) => VideoThumb(video: videos[i], onTap: () => onOpen(i)),
  );
}
