import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/ui/fliq_theme.dart';
import 'post_queue.dart';

/// The little card on the home screen while posts go up in the background,
/// like TikTok's: the cover with a progress ring, "Posting 42%" /
/// "Processing…" / "Posted", and Retry or ✕ if it failed. Shows nothing when
/// the queue is empty.
class PostProgressChips extends StatelessWidget {
  const PostProgressChips({super.key});

  @override
  Widget build(BuildContext context) {
    final queue = context.watch<PostQueue>();
    final jobs = queue.jobs;
    if (jobs.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final j in jobs)
          Padding(
            key: ValueKey(j.id),
            padding: const EdgeInsets.only(bottom: 8),
            child: _PostChip(job: j, queue: queue),
          ),
      ],
    );
  }
}

class _PostChip extends StatelessWidget {
  const _PostChip({required this.job, required this.queue});
  final PostJob job;
  final PostQueue queue;

  String get _label => switch (job.phase) {
    PostPhase.uploading =>
      job.isDraft
          ? 'Saving ${(job.progress * 100).round()}%'
          : 'Posting ${(job.progress * 100).round()}%',
    PostPhase.processing => 'Processing…',
    PostPhase.done => switch (job.status) {
      'draft' => 'Saved to drafts',
      'scheduled' => 'Scheduled',
      'processing' => 'Almost ready',
      _ => 'Posted',
    },
    PostPhase.failed => job.isDraft ? "Couldn't save" : "Couldn't post",
  };

  @override
  Widget build(BuildContext context) {
    final failed = job.phase == PostPhase.failed;
    return Material(
      key: const Key('post_chip'),
      color: const Color(0xD916161E),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: failed ? FliqColors.danger : const Color(0x21FFFFFF),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 6, 4, 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _thumb(),
            const SizedBox(width: 8),
            Text(
              _label,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
            if (failed) ...[
              const SizedBox(width: 4),
              TextButton(
                key: const Key('post_chip_retry'),
                style: TextButton.styleFrom(
                  foregroundColor: FliqColors.magenta,
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => queue.retry(job),
                child: const Text('Retry'),
              ),
              IconButton(
                key: const Key('post_chip_dismiss'),
                tooltip: 'Discard',
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                onPressed: () => queue.dismiss(job),
                icon: const Icon(Icons.close, color: FliqColors.muted),
              ),
            ] else
              const SizedBox(width: 6),
          ],
        ),
      ),
    );
  }

  Widget _thumb() {
    final path = job.coverPath;
    final picture = path == null
        ? Icon(
            job.isPhoto ? Icons.image_outlined : Icons.movie_outlined,
            size: 18,
            color: FliqColors.muted,
          )
        : Image.file(
            File(path),
            fit: BoxFit.cover,
            width: 36,
            height: 48,
            errorBuilder: (_, _, _) => const Icon(
              Icons.movie_outlined,
              size: 18,
              color: FliqColors.muted,
            ),
          );
    final Widget overlay = switch (job.phase) {
      PostPhase.uploading => _ring(job.progress),
      PostPhase.processing => _ring(null),
      PostPhase.done => const Icon(
        Icons.check_circle,
        size: 22,
        color: Colors.white,
      ),
      PostPhase.failed => const Icon(
        Icons.error_outline,
        size: 22,
        color: FliqColors.danger,
      ),
    };
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 36,
        height: 48,
        color: FliqColors.surface3,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(child: picture),
            const ColoredBox(color: Color(0x66000000)),
            Center(child: overlay),
          ],
        ),
      ),
    );
  }

  Widget _ring(double? value) => SizedBox(
    width: 20,
    height: 20,
    child: CircularProgressIndicator(
      value: value,
      strokeWidth: 2.5,
      color: Colors.white,
      backgroundColor: Colors.white24,
    ),
  );
}
