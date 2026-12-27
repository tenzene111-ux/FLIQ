import 'dart:async';
import 'dart:convert';

import '../models/caption.dart';
import '../models/video.dart';
import '../networking/api_client.dart';
import '../networking/api_exception.dart';

/// The choices on the post screen, sent with a video or photo post.
class PostOptions {
  const PostOptions({
    this.caption = '',
    this.privacy = 'everyone',
    this.allowComments = true,
    this.allowDuet = true,
    this.allowStitch = true,
    this.allowDownload = true,
    this.draft = false,
    this.soundId,
    this.duetOfId,
    this.stitchOfId,
    this.replyToCommentId,
    this.poll,
    this.coverDataUrl,
    this.captions = const [],
    this.location,
    this.scheduledFor,
  });

  final String caption;

  /// A place name shown under the post (tapping it lists videos from there).
  final String? location;
  final String privacy;

  /// Goes out by itself at this time instead of right away.
  final DateTime? scheduledFor;
  final bool allowComments;
  final bool allowDuet;
  final bool allowStitch;
  final bool allowDownload;
  final bool draft;
  final String? soundId;
  final String? duetOfId;
  final String? stitchOfId;
  final String? replyToCommentId;

  /// A poll/question sticker as JSON ({kind, question, options}).
  final Map<String, dynamic>? poll;

  /// A small JPEG cover as a data: URL (used when the server stores the
  /// file itself; Cloudflare makes its own cover).
  final String? coverDataUrl;

  /// Auto captions for the finished video (shown to viewers).
  final List<CaptionSegment> captions;

  /// The same options with a cover added (made just before uploading).
  PostOptions copyWith({String? coverDataUrl}) => PostOptions(
    caption: caption,
    privacy: privacy,
    allowComments: allowComments,
    allowDuet: allowDuet,
    allowStitch: allowStitch,
    allowDownload: allowDownload,
    draft: draft,
    soundId: soundId,
    duetOfId: duetOfId,
    stitchOfId: stitchOfId,
    replyToCommentId: replyToCommentId,
    poll: poll,
    coverDataUrl: coverDataUrl ?? this.coverDataUrl,
    captions: captions,
    location: location,
    scheduledFor: scheduledFor,
  );

  Map<String, String> get fields => {
    'caption': caption,
    'privacy': privacy,
    'allowComments': '$allowComments',
    'allowDuet': '$allowDuet',
    'allowStitch': '$allowStitch',
    'allowDownload': '$allowDownload',
    'status': draft ? 'draft' : 'published',
    if (scheduledFor != null && !draft)
      'scheduledFor': scheduledFor!.toUtc().toIso8601String(),
    if (soundId != null) 'soundId': soundId!,
    if (location != null && location!.trim().isNotEmpty)
      'location': location!.trim(),
    if (duetOfId != null) 'duetOfId': duetOfId!,
    if (stitchOfId != null) 'stitchOfId': stitchOfId!,
    if (replyToCommentId != null) 'replyToCommentId': replyToCommentId!,
    if (poll != null) 'poll': jsonEncode(poll),
    if (captions.isNotEmpty)
      'captions': jsonEncode([for (final c in captions) c.toJson()]),
  };
}

/// Posting a video from the phone (Phase 4). When the server has Cloudflare
/// Stream set up, the file goes straight to Cloudflare (no size limit from the
/// website) and the post goes live once Stream has encoded it; otherwise it is
/// uploaded to /api/videos like the website's old path.
class UploadsApi {
  UploadsApi(this.client, {this.pollEvery = const Duration(seconds: 3)});
  final ApiClient client;
  final Duration pollEvery;

  /// Uploads [file] and creates the post. [onProgress] gets 0..1 while the
  /// file uploads; [onProcessing] is called once it waits for Cloudflare.
  /// Returns the post's status: "published", "scheduled", "draft", or "processing" if
  /// Cloudflare is still busy after the wait (it goes live by itself later).
  /// Uploads a clip for a FLIQ CHOICE story. It's posted with status
  /// "branch", so it never shows in feeds or on profiles, only in the story.
  /// Returns the new video (its status is "processing" while Cloudflare
  /// encodes it).
  Future<FliqVideo> postChoiceClip({
    required UploadFile file,
    required String caption,
    int? durationSeconds,
    void Function(double fraction)? onProgress,
  }) async {
    final fields = <String, String>{
      'postType': 'video',
      'caption': caption,
      'status': 'branch',
      'allowDuet': 'false',
      'allowStitch': 'false',
      if (durationSeconds != null) 'duration': '$durationSeconds',
    };
    final uid = await _uploadToStream(file, onProgress);
    final data = await client.postForm(
      '/videos',
      fields: {...fields, 'streamUid': ?uid},
      file: uid == null ? file : null,
      fileField: 'video',
      onProgress: uid == null ? onProgress : null,
    );
    return FliqVideo.fromJson((data['video'] as Map).cast<String, dynamic>());
  }

  Future<String> postVideo({
    required UploadFile file,
    required String caption,
    String privacy = 'everyone',
    bool allowComments = true,
    int? durationSeconds,
    PostOptions? options,
    void Function(double fraction)? onProgress,
    void Function()? onProcessing,
    Future<void> Function(String videoId)? onPosted,
    int maxChecks = 60,
  }) async {
    final fields = <String, String>{
      'postType': 'video',
      ...(options ??
              PostOptions(
                caption: caption,
                privacy: privacy,
                allowComments: allowComments,
              ))
          .fields,
      if (durationSeconds != null) 'duration': '$durationSeconds',
    };

    final uid = await _uploadToStream(file, onProgress);
    if (uid == null) {
      // Direct uploads are off on this server: send the file with the post.
      final data = await client.postForm(
        '/videos',
        fields: {
          ...fields,
          if (options?.coverDataUrl != null) 'cover': options!.coverDataUrl!,
        },
        file: file,
        fileField: 'video',
        onProgress: onProgress,
      );
      final id = (data['video'] as Map?)?['id'] as String?;
      if (id != null) await onPosted?.call(id);
      return (data['video'] as Map?)?['status'] as String? ?? 'published';
    }

    final made = await client.postForm(
      '/videos',
      fields: {...fields, 'streamUid': uid},
    );
    final madeId = (made['video'] as Map?)?['id'] as String?;
    if (madeId != null) await onPosted?.call(madeId);
    onProcessing?.call();
    for (var i = 0; i < maxChecks; i++) {
      final status = (await client.get('/uploads/video/$uid'))['status'];
      if (status == 'failed') {
        throw ApiException(
          422,
          "Cloudflare couldn't process this video. Try another one.",
        );
      }
      if (status is String && status != 'processing') return status;
      await Future<void>.delayed(pollEvery);
    }
    return 'processing';
  }

  /// Posts pictures as a photo post. They go straight to Cloudflare R2 when
  /// the server has it set up, otherwise with the post. Returns the status.
  Future<String> postPhotos({
    required List<UploadFile> photos,
    required PostOptions options,
    void Function(double fraction)? onProgress,
  }) async {
    final fields = {
      'postType': 'photo',
      ...options.fields,
      'duration': '${photos.length * 3}',
    };
    final urls = await _uploadPhotos(photos, onProgress);
    final Map<String, dynamic> data;
    if (urls == null) {
      data = await client.postForm(
        '/videos',
        fields: fields,
        files: [for (final p in photos) MapEntry('photos', p)],
        onProgress: onProgress,
      );
    } else {
      data = await client.postForm(
        '/videos',
        fields: fields,
        repeatedFields: [for (final u in urls) MapEntry('photoUrls', u)],
      );
    }
    return (data['video'] as Map?)?['status'] as String? ??
        (options.draft ? 'draft' : 'published');
  }

  Future<List<String>?> _uploadPhotos(
    List<UploadFile> photos,
    void Function(double)? onProgress,
  ) async {
    final urls = List<String?>.filled(photos.length, null);
    final done = List<double>.filled(photos.length, 0);
    void report() =>
        onProgress?.call(done.fold<double>(0, (a, b) => a + b) / photos.length);
    // The server signs up to 10 uploads of one picture type at a time.
    final batches = <List<int>>[];
    for (final type in photos.map((p) => p.contentType).toSet()) {
      final all = [
        for (var i = 0; i < photos.length; i++)
          if (photos[i].contentType == type) i,
      ];
      for (var k = 0; k < all.length; k += 10) {
        batches.add(all.sublist(k, (k + 10).clamp(0, all.length)));
      }
    }
    for (final indexes in batches) {
      final type = photos[indexes.first].contentType;
      final Map<String, dynamic> data;
      try {
        data = await client.post(
          '/uploads/direct',
          body: {'kind': 'image', 'contentType': type, 'count': indexes.length},
        );
      } on ApiException catch (e) {
        if (e.statusCode == 404) return null;
        rethrow;
      }
      final slots = (data['uploads'] as List?) ?? const [];
      if (slots.length < indexes.length) return null;
      for (var n = 0; n < indexes.length; n++) {
        final i = indexes[n];
        final slot = (slots[n] as Map).cast<String, dynamic>();
        final status = await client.putToUrl(
          slot['uploadUrl'] as String,
          photos[i],
          onProgress: (f) {
            done[i] = f;
            report();
          },
        );
        if (status < 200 || status >= 300) {
          throw ApiException(
            status,
            "A photo upload didn't go through. Try again.",
          );
        }
        urls[i] = slot['publicUrl'] as String;
      }
    }
    return urls.cast<String>();
  }

  Future<String?> _uploadToStream(
    UploadFile file,
    void Function(double)? onProgress,
  ) async {
    final Map<String, dynamic> link;
    try {
      link = await client.post('/uploads/direct', body: {'kind': 'video'});
    } on ApiException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
    final url = link['uploadUrl'];
    final uid = link['uid'];
    if (url is! String || uid is! String) return null;
    final status = await client.uploadToUrl(
      url,
      file,
      field: (link['field'] as String?) ?? 'file',
      onProgress: onProgress,
    );
    if (status < 200 || status >= 300) {
      throw ApiException(
        status,
        "The video upload didn't go through. Try again.",
      );
    }
    return uid;
  }
}
