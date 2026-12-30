import 'dart:convert';

import 'package:fliq_mobile/core/data/uploads_api.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/core/networking/api_exception.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../helpers/in_memory_token_storage.dart';

UploadFile clip() => UploadFile(
  name: 'clip.mp4',
  contentType: 'video/mp4',
  length: 4096,
  open: () => Stream.value(List.filled(4096, 1)),
);

void main() {
  test(
    'sends the video straight to Cloudflare, then waits for it to go live',
    () async {
      final seen = <String>[];
      var checks = 0;
      final progress = <double>[];
      var processing = false;
      final client = MockClient((r) async {
        seen.add('${r.method} ${r.url}');
        if (r.url.path == '/api/uploads/direct') {
          expect(jsonDecode(r.body), {'kind': 'video'});
          return http.Response(
            jsonEncode({
              'uploadUrl': 'https://upload.cloudflare.test/abc',
              'uid': 'abc',
              'field': 'file',
            }),
            200,
          );
        }
        if (r.url.host == 'upload.cloudflare.test') {
          expect(r.headers.containsKey('Authorization'), isFalse);
          expect(r.headers['content-type'], startsWith('multipart/form-data'));
          expect(r.body, contains('name="file"'));
          return http.Response('{}', 200);
        }
        if (r.url.path == '/api/videos') {
          expect(r.headers['Authorization'], 'Bearer tok');
          expect(r.body, contains('name="streamUid"'));
          expect(r.body, contains('My caption'));
          expect(r.body, isNot(contains('name="video"')));
          return http.Response(
            jsonEncode({
              'video': {'id': 'v1', 'status': 'processing'},
            }),
            201,
          );
        }
        if (r.url.path == '/api/uploads/video/abc') {
          checks++;
          return http.Response(
            jsonEncode({'status': checks < 2 ? 'processing' : 'published'}),
            200,
          );
        }
        return http.Response('{}', 404);
      });
      final api = UploadsApi(
        ApiClient(
          baseUrl: 'http://test/api',
          tokenStorage: InMemoryTokenStorage('tok'),
          client: client,
        ),
        pollEvery: Duration.zero,
      );
      final status = await api.postVideo(
        file: clip(),
        caption: 'My caption',
        onProgress: progress.add,
        onProcessing: () => processing = true,
      );
      expect(status, 'published');
      expect(processing, isTrue);
      expect(checks, 2);
      expect(progress.last, 1.0);
    },
  );

  test(
    'falls back to uploading through FLIQ when direct uploads are off',
    () async {
      final client = MockClient((r) async {
        if (r.url.path == '/api/uploads/direct')
          return http.Response(jsonEncode({'error': 'off'}), 404);
        if (r.url.path == '/api/videos') {
          expect(r.body, contains('name="video"; filename="clip.mp4"'));
          return http.Response(
            jsonEncode({
              'video': {'id': 'v1', 'status': 'published'},
            }),
            201,
          );
        }
        return http.Response('{}', 500);
      });
      final api = UploadsApi(
        ApiClient(
          baseUrl: 'http://test/api',
          tokenStorage: InMemoryTokenStorage('tok'),
          client: client,
        ),
      );
      expect(await api.postVideo(file: clip(), caption: ''), 'published');
    },
  );

  test("reports Cloudflare's failure plainly", () async {
    final client = MockClient((r) async {
      if (r.url.path == '/api/uploads/direct')
        return http.Response(
          jsonEncode({'uploadUrl': 'https://u.test/x', 'uid': 'x'}),
          200,
        );
      if (r.url.path == '/api/uploads/video/x')
        return http.Response(jsonEncode({'status': 'failed'}), 200);
      return http.Response('{}', 200);
    });
    final api = UploadsApi(
      ApiClient(
        baseUrl: 'http://test/api',
        tokenStorage: InMemoryTokenStorage('tok'),
        client: client,
      ),
    );
    expect(
      api.postVideo(file: clip(), caption: ''),
      throwsA(isA<ApiException>()),
    );
  });
}
