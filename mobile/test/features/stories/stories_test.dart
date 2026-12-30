import 'dart:convert';
import 'dart:typed_data';

import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/auth/fliq_user.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/stories/story_tray.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../helpers/in_memory_token_storage.dart';

void main() {
  final seen = <String>[];
  final bodies = <String, String>{};

  setUp(() {
    seen.clear();
    bodies.clear();
  });

  final client = MockClient((r) async {
    final key = '${r.method} ${r.url.path}';
    seen.add(key);
    bodies[key] = r.body;
    switch (key) {
      case 'GET /api/stories/feed':
        return http.Response(
          jsonEncode({
            'groups': [
              {
                'user': {
                  'id': 'u2',
                  'username': 'karma',
                  'displayName': 'Karma',
                },
                'viewed': false,
                'stories': [
                  {
                    'id': 'st1',
                    'mediaUrl': 'https://cdn.test/a.jpg',
                    'mediaType': 'image',
                    'text': 'Punakha today',
                    'createdAt': DateTime.now().toIso8601String(),
                  },
                ],
              },
            ],
          }),
          200,
        );
      case 'POST /api/uploads/direct':
        return http.Response(
          jsonEncode({
            'uploadUrl': 'https://r2.test/put',
            'publicUrl': 'https://pub.test/s.jpg',
          }),
          200,
        );
      case 'POST /api/stories':
        return http.Response(
          jsonEncode({
            'story': {'id': 'new'},
          }),
          201,
        );
    }
    return http.Response('{}', 200);
  });

  Future<void> pump(WidgetTester tester) async {
    final api = ApiClient(
      baseUrl: 'http://test/api',
      tokenStorage: InMemoryTokenStorage('tok'),
      client: client,
    );
    final auth = AuthState(
      repository: AuthRepository(
        apiClient: api,
        tokenStorage: InMemoryTokenStorage('tok'),
      ),
    )..user = FliqUser(id: 'u1', username: 'alice', displayName: 'Alice');
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<FliqApi>.value(value: FliqApi(api)),
          ChangeNotifierProvider<AuthState>.value(value: auth),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: StoryTray(
              pickMedia: () async => XFile.fromData(
                Uint8List(500),
                name: 'me.jpg',
                path: 'me.jpg',
                mimeType: 'image/jpeg',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows stories and opens them', (tester) async {
    await pump(tester);
    expect(find.text('Your story'), findsOneWidget);
    expect(find.text('karma'), findsOneWidget);

    await tester.tap(find.byKey(const Key('story_karma')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Punakha today'), findsOneWidget);
    expect(seen, contains('POST /api/stories/st1/view'));

    await tester.tap(find.byKey(const Key('story_close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('story_viewer')), findsNothing);
  });

  testWidgets('posts a new story straight to R2', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const Key('story_add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('story_text')), 'Hello!');
    await tester.tap(find.byKey(const Key('share_story')));
    await tester.pumpAndSettle();

    expect(
      seen,
      containsAllInOrder([
        'POST /api/uploads/direct',
        'PUT /put',
        'POST /api/stories',
      ]),
    );
    expect(jsonDecode(bodies['POST /api/uploads/direct']!), {
      'kind': 'story',
      'contentType': 'image/jpeg',
    });
    expect(jsonDecode(bodies['POST /api/stories']!), {
      'mediaUrl': 'https://pub.test/s.jpg',
      'mediaType': 'image',
      'text': 'Hello!',
    });
    expect(find.text('Story posted'), findsOneWidget);
  });
}
