import 'dart:async';

import '../networking/api_client.dart';
import '../networking/api_exception.dart';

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
  /// Returns the post's status: "published", "draft", or "processing" if
  /// Cloudflare is still busy after the wait (it goes live by itself later).
  Future<String> postVideo({
    required UploadFile file,
    required String caption,
    String privacy = 'everyone',
    bool allowComments = true,
    int? durationSeconds,
    void Function(double fraction)? onProgress,
    void Function()? onProcessing,
    int maxChecks = 60,
  }) async {
    final fields = <String, String>{
      'postType': 'video',
      'caption': caption,
      'privacy': privacy,
      'allowComments': '$allowComments',
      'status': 'published',
      if (durationSeconds != null) 'duration': '$durationSeconds',
    };

    final uid = await _uploadToStream(file, onProgress);
    if (uid == null) {
      // Direct uploads are off on this server: send the file with the post.
      final data = await client.postForm(
        '/videos',
        fields: fields,
        file: file,
        fileField: 'video',
        onProgress: onProgress,
      );
      return (data['video'] as Map?)?['status'] as String? ?? 'published';
    }

    await client.postForm('/videos', fields: {...fields, 'streamUid': uid});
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
