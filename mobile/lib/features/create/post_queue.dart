import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/networking/api_exception.dart';

/// What a post screen pops with once its post has been handed to the
/// [PostQueue]: the upload carries on in the background, so there's no final
/// status yet. Screens that show "Posted!" should stay quiet for this one;
/// the queue tells the person when it's done.
const kPostQueued = 'queued';

enum PostPhase { uploading, processing, done, failed }

/// Runs one post: reports upload progress (0..1), says when it's waiting for
/// Cloudflare, and returns the post's status ("published", "scheduled", "draft" or
/// "processing").
typedef PostRunner = Future<String> Function(
  void Function(double fraction) onProgress,
  void Function() onProcessing,
);

/// One video or photo post going up in the background.
class PostJob {
  PostJob({
    required this.run,
    this.coverPath,
    this.isPhoto = false,
    this.isDraft = false,
    this.afterPost,
  }) : id = '${DateTime.now().microsecondsSinceEpoch}-${_next++}';

  static var _next = 0;

  final String id;
  final PostRunner run;

  /// A local picture for the little chip (the video's cover or first photo).
  final String? coverPath;
  final bool isPhoto;
  final bool isDraft;

  /// Runs once after the post went through (for example, deleting the local
  /// draft it came from). Errors here are ignored.
  final Future<void> Function()? afterPost;

  PostPhase phase = PostPhase.uploading;
  double progress = 0;
  String? status;
  String? error;
  int attempts = 0;
}

/// Something the queue wants the person to hear about.
class PostEvent {
  const PostEvent(this.job);
  final PostJob job;
  bool get failed => job.phase == PostPhase.failed;
}

/// Posts videos and photos in the background, like TikTok: the post screen
/// hands its post over and closes straight away, a small chip on the home
/// screen shows how it's going, and [events] says when each one is done or
/// failed (with a retry). Lives above the navigator, so leaving the screen
/// you posted from doesn't stop it.
class PostQueue extends ChangeNotifier {
  PostQueue({this.keepDoneFor = const Duration(seconds: 3)});

  /// How long a finished post stays on the chip (with its tick) before it
  /// goes away.
  final Duration keepDoneFor;

  final _jobs = <PostJob>[];
  final _events = StreamController<PostEvent>.broadcast();
  bool _disposed = false;

  List<PostJob> get jobs => List.unmodifiable(_jobs);

  /// Done or failed, once per attempt.
  Stream<PostEvent> get events => _events.stream;

  bool get isBusy => _jobs.any(
    (j) => j.phase == PostPhase.uploading || j.phase == PostPhase.processing,
  );

  /// Starts [job] right away (several can go up at once).
  PostJob add(PostJob job) {
    _jobs.add(job);
    _notify();
    unawaited(_start(job));
    return job;
  }

  /// Tries a failed post again from the start.
  void retry(PostJob job) {
    if (job.phase != PostPhase.failed || !_jobs.contains(job)) return;
    unawaited(_start(job));
  }

  /// Drops a failed (or finished) post from the chip.
  void dismiss(PostJob job) {
    if (job.phase == PostPhase.uploading || job.phase == PostPhase.processing) {
      return;
    }
    if (_jobs.remove(job)) _notify();
  }

  Future<void> _start(PostJob job) async {
    job
      ..phase = PostPhase.uploading
      ..progress = 0
      ..error = null
      ..attempts += 1;
    _notify();
    try {
      final status = await job.run(
        (f) {
          if (job.phase != PostPhase.uploading) return;
          job.progress = f.clamp(0.0, 1.0);
          _notify();
        },
        () {
          job
            ..phase = PostPhase.processing
            ..progress = 1;
          _notify();
        },
      );
      job
        ..phase = PostPhase.done
        ..status = status
        ..progress = 1;
      try {
        await job.afterPost?.call();
      } catch (_) {}
    } on ApiException catch (e) {
      job
        ..phase = PostPhase.failed
        ..error = e.message;
    } catch (_) {
      job
        ..phase = PostPhase.failed
        ..error = "Couldn't post. Check your connection and try again.";
    }
    if (_disposed) return;
    _notify();
    _events.add(PostEvent(job));
    if (job.phase == PostPhase.done) {
      Timer(keepDoneFor, () {
        if (!_disposed && _jobs.remove(job)) _notify();
      });
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _events.close();
    super.dispose();
  }
}
