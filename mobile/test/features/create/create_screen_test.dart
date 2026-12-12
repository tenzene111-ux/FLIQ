import 'dart:convert';
import 'dart:typed_data';

import 'package:fliq_mobile/core/data/uploads_api.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/create/create_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../helpers/in_memory_token_storage.dart';

void main() {
  testWidgets('pick a video, add a caption and post it', (tester) async {
    final posted = <String>[];
    final client = MockClient((r) async {
      posted.add(r.url.path);
      if (r.url.path == '/api/uploads/direct')
        return http.Response(
          jsonEncode({'uploadUrl': 'https://up.test/u1', 'uid': 'u1'}),
          200,
        );
      if (r.url.path == '/api/videos') {
        expect(r.body, contains('Hello Thimphu #fliq'));
        expect(r.body, contains('followers'));
        return http.Response(
          jsonEncode({
            'video': {'id': 'v1'},
          }),
          201,
        );
      }
      if (r.url.path == '/api/uploads/video/u1')
        return http.Response(jsonEncode({'status': 'published'}), 200);
      return http.Response('{}', 200);
    });
    final uploads = UploadsApi(
      ApiClient(
        baseUrl: 'http://test/api',
        tokenStorage: InMemoryTokenStorage('tok'),
        client: client,
      ),
      pollEvery: Duration.zero,
    );
    String? result;
    await tester.pumpWidget(
      Provider<UploadsApi>.value(
        value: uploads,
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await Navigator.of(context).push<String>(
                  MaterialPageRoute(
                    builder: (_) => CreateScreen(
                      pickVideo: (source) async => XFile.fromData(
                        Uint8List(2048),
                        name: 'clip.mp4',
                        path: 'clip.mp4',
                        mimeType: 'video/mp4',
                        length: 2048,
                      ),
                    ),
                  ),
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

    await tester.tap(find.byKey(const Key('choose_video')));
    await tester.pumpAndSettle();
    expect(find.text('clip.mp4'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('caption_field')),
      'Hello Thimphu #fliq',
    );
    await tester.tap(find.text('Followers'));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('post_button')));
    await tester.tap(find.byKey(const Key('post_button')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();

    expect(result, 'published');
    expect(
      posted,
      containsAllInOrder([
        '/api/uploads/direct',
        '/u1',
        '/api/videos',
        '/api/uploads/video/u1',
      ]),
    );
  });
}
