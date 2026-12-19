import 'dart:convert';
import 'dart:typed_data';

import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/data/uploads_api.dart';
import 'package:fliq_mobile/core/models/video.dart';
import 'package:fliq_mobile/features/create/edit_draft.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/create/create_screen.dart';
import 'package:fliq_mobile/features/create/media_tools.dart';
import 'package:fliq_mobile/features/create/post_queue.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_media_tools.dart';
import '../../helpers/in_memory_token_storage.dart';

class _Server {
  final seen = <String>[];
  final bodies = <String, String>{};

  late final client = MockClient((r) async {
    seen.add('${r.method} ${r.url.path}');
    bodies[r.url.path] = r.body;
    switch (r.url.path) {
      case '/api/sounds':
        return http.Response(
          jsonEncode({
            'sounds': [
              {
                'id': 's1',
                'title': 'Dragon Beat',
                'artist': 'Pema',
                'audioUrl': 'https://cdn.test/s1.mp3',
                'coverUrl': 'https://cdn.test/s1.jpg',
                'duration': 20,
              },
            ],
          }),
          200,
        );
      case '/api/uploads/direct':
        final body = jsonDecode(r.body) as Map;
        if (body['kind'] == 'image') {
          return http.Response(
            jsonEncode({
              'uploads': [
                for (var i = 0; i < (body['count'] as int); i++)
                  {
                    'uploadUrl': 'https://r2.test/put$i',
                    'publicUrl': 'https://pub.test/p$i.jpg',
                  },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({'uploadUrl': 'https://up.test/u1', 'uid': 'u1'}),
          200,
        );
      case '/api/videos':
        return http.Response(
          jsonEncode({
            'video': {'id': 'v1', 'status': 'published'},
          }),
          201,
        );
      case '/api/uploads/video/u1':
        return http.Response(jsonEncode({'status': 'published'}), 200);
    }
    return http.Response('{}', 200);
  });

  late final api = ApiClient(
    baseUrl: 'http://test/api',
    tokenStorage: InMemoryTokenStorage('tok'),
    client: client,
  );
}

Future<void> _open(
  WidgetTester tester,
  _Server server,
  FakeMediaTools tools,
  Widget screen,
  void Function(String?) onResult, {
  PostQueue? queue,
}) async {
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<PostQueue>.value(
          value: queue ?? PostQueue(keepDoneFor: Duration.zero),
        ),
        Provider<UploadsApi>.value(
          value: UploadsApi(server.api, pollEvery: Duration.zero),
        ),
        Provider<FliqApi>.value(value: FliqApi(server.api)),
        Provider<MediaTools>.value(value: tools),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              onResult(
                await Navigator.of(context)
                    .push<String>(MaterialPageRoute(builder: (_) => screen)),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('upload a video, add text, a filter and a sound, then post it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final server = _Server();
    final tools = FakeMediaTools();
    final queue = PostQueue(keepDoneFor: const Duration(hours: 1));
    final events = <PostEvent>[];
    queue.events.listen(events.add);
    String? result;
    await tester.pumpWidget(const SizedBox());
    await _open(
      tester,
      server,
      tools,
      Builder(
        builder: (context) => CreateScreen(
          pickVideo: (source) async => XFile.fromData(
            Uint8List(2048),
            name: 'clip.mp4',
            path: 'clip.mp4',
            mimeType: 'video/mp4',
          ),
        ),
      ),
      (r) => result = r,
      queue: queue,
    );

    expect(find.text('Record video'), findsOneWidget);
    await tester.tap(find.byKey(const Key('create_video')));
    await _settle(tester);

    // No camera in tests: the camera says so, and Upload still works.
    expect(find.byKey(const Key('camera_error')), findsOneWidget);
    await tester.tap(find.byKey(const Key('camera_upload')));
    await _settle(tester);

    // Joined into one 720x1280 video, then the editor opens.
    expect(tools.runs, hasLength(1));
    expect(tools.runs.first, contains('-filter_complex'));
    expect(find.byKey(const Key('editor_next')), findsOneWidget);

    // Text.
    await tester.tap(find.byKey(const Key('tool_text')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('text_input')), 'Kuzu zangpo!');
    await tester.tap(find.byKey(const Key('text_done')));
    await tester.pumpAndSettle();
    expect(find.text('Kuzu zangpo!'), findsOneWidget);

    // Filter.
    await tester.tap(find.byKey(const Key('tool_filters')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('filter_vivid')));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byKey(const Key('filter_vivid')))).pop();
    await tester.pumpAndSettle();

    // Sound.
    await tester.tap(find.byKey(const Key('tool_sound')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('use_sound_s1')));
    await _settle(tester);
    expect(find.textContaining('Dragon Beat'), findsOneWidget);

    // Make the video.
    await tester.tap(find.byKey(const Key('editor_next')));
    await _settle(tester);
    await _settle(tester);
    expect(tools.downloads, ['https://cdn.test/s1.mp3']);
    final export = tools.runs[1];
    final graph = export[export.indexOf('-filter_complex') + 1];
    expect(graph, contains('colorchannelmixer'));
    expect(graph, contains('overlay=0:0'));
    expect(graph, contains('amix'));

    // Post.
    expect(find.byKey(const Key('post_button')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('caption_field')),
      'Hello Thimphu #fliq',
    );
    await tester.enterText(find.byKey(const Key('location_field')), 'Thimphu');
    // Real file reads: let them run on the real clock.
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('post_button')));
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    await _settle(tester);

    expect(
      server.seen,
      containsAllInOrder([
        'POST /api/uploads/direct',
        'POST /u1',
        'POST /api/videos',
        'GET /api/uploads/video/u1',
      ]),
    );
    final post = server.bodies['/api/videos']!;
    expect(post, contains('Hello Thimphu #fliq'));
    expect(post, contains('name="soundId"'));
    expect(post, contains('name="location"'));
    expect(post, contains('name="allowDuet"'));
    // The post screen closed straight away; the upload finished in the
    // background and the queue reported it.
    expect(result, kPostQueued);
    expect(queue.jobs.single.phase, PostPhase.done);
    expect(queue.jobs.single.status, 'published');
    expect(events.single.failed, isFalse);
  });

  testWidgets('pick photos and post them', (tester) async {
    final server = _Server();
    String? result;
    await _open(
      tester,
      server,
      FakeMediaTools(),
      CreateScreen(
        pickPhotos: () async => [
          XFile.fromData(
            Uint8List(300),
            name: 'a.jpg',
            path: 'a.jpg',
            mimeType: 'image/jpeg',
          ),
          XFile.fromData(
            Uint8List(400),
            name: 'b.png',
            path: 'b.png',
            mimeType: 'image/png',
          ),
        ],
      ),
      (r) => result = r,
    );

    await tester.tap(find.byKey(const Key('create_photo')));
    await _settle(tester);
    expect(find.text('2\nphotos'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('caption_field')), 'Paro');
    await tester.tap(find.byKey(const Key('post_button')));
    await _settle(tester);

    expect(
      server.seen,
      containsAllInOrder([
        'POST /api/uploads/direct',
        'PUT /put0',
        'POST /api/uploads/direct',
        'PUT /put0',
        'POST /api/videos',
      ]),
    );
    final post = server.bodies['/api/videos']!;
    expect(post, contains('name="postType"\r\n\r\nphoto'));
    expect(post, contains('https://pub.test/p0.jpg'));
    expect('name="photoUrls"'.allMatches(post), hasLength(2));
    expect(result, kPostQueued);
  });

  testWidgets('duet downloads the video and opens the split camera', (
    tester,
  ) async {
    final server = _Server();
    final tools = FakeMediaTools(seconds: 12);
    final video = FliqVideo.fromJson({
      'id': 'v9',
      'caption': 'Tshechu dance',
      'postType': 'video',
      'videoUrl': 'https://cdn.test/v9.mp4',
      'duration': 12,
      'allowDuet': true,
      'user': {'id': 'u2', 'username': 'karma'},
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<UploadsApi>.value(value: UploadsApi(server.api)),
          Provider<FliqApi>.value(value: FliqApi(server.api)),
          Provider<MediaTools>.value(value: tools),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => startRemix(context, video, RemixKind.duet),
              child: const Text('duet'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('duet'));
    await _settle(tester);

    expect(tools.downloads, ['https://cdn.test/v9.mp4']);
    expect(find.text('Duet with @karma'), findsOneWidget);
    expect(find.byKey(const Key('record_button')), findsOneWidget);
  });
}
