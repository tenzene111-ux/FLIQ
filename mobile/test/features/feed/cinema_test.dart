import 'dart:convert';

import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/feed/video_page.dart';
import 'package:fliq_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:video_player/video_player.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/fake_video_player.dart';
import '../../helpers/in_memory_token_storage.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// The post facing you: the one whose buttons can be used.
String _middle(WidgetTester tester) => tester
    .widgetList<VideoPage>(find.byType(VideoPage))
    .singleWhere((p) => p.isActive)
    .video
    .id;

Future<FakeFliqServer> _open(WidgetTester tester, {bool photos = false}) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final server = FakeFliqServer();
  final storage = InMemoryTokenStorage('tok-1');
  final client = MockClient((r) async {
    final res = await http.Response.fromStream(
      await server.client.send(
        http.Request(r.method, r.url)
          ..headers.addAll(r.headers)
          ..bodyBytes = r.bodyBytes,
      ),
    );
    if (!photos || !r.url.path.endsWith('/feed')) return res;
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final first = (body['videos'] as List).first as Map<String, dynamic>;
    first['postType'] = 'photo';
    first['videoUrl'] = null;
    first['photos'] = ['/a.jpg', '/b.jpg', '/c.jpg'];
    return http.Response(jsonEncode(body), 200);
  });
  await tester.pumpWidget(
    FliqApp(
      tokenStorage: storage,
      apiClient: ApiClient(
        baseUrl: 'http://test/api',
        tokenStorage: storage,
        client: client,
      ),
    ),
  );
  await _settle(tester);
  return server;
}

void main() {
  late FakeVideoPlayer player;
  setUp(() {
    player = FakeVideoPlayer.install();
    feedClean.value = false;
  });

  testWidgets('swiping sideways goes to the next video and back', (
    tester,
  ) async {
    await _open(tester);
    expect(_middle(tester), 'v1');
    await tester.fling(
      find.byType(VideoPage).first,
      const Offset(-250, 0),
      900,
    );
    await _settle(tester);
    expect(_middle(tester), 'v2');
    await tester.flingFrom(const Offset(150, 300), const Offset(200, 0), 900);
    await _settle(tester);
    expect(_middle(tester), 'v1');
  });

  testWidgets('swiping up still works, and down on the first one refreshes', (
    tester,
  ) async {
    final server = await _open(tester);
    await tester.flingFrom(const Offset(195, 400), const Offset(0, -200), 900);
    await _settle(tester);
    expect(_middle(tester), 'v2');
    await tester.flingFrom(const Offset(195, 200), const Offset(0, 200), 900);
    await _settle(tester);
    expect(_middle(tester), 'v1');
    final before = server.hits('GET', '/videos/feed').length;
    await tester.flingFrom(const Offset(195, 200), const Offset(0, 200), 900);
    await _settle(tester);
    expect(server.hits('GET', '/videos/feed').length, greaterThan(before));
    expect(_middle(tester), 'v1');
  });

  testWidgets('tapping the video at the side brings it forward', (
    tester,
  ) async {
    await _open(tester);
    await tester.tapAt(const Offset(380, 350));
    await tester.pump(const Duration(milliseconds: 400));
    await _settle(tester);
    expect(_middle(tester), 'v2');
  });

  testWidgets('a video swiped past gives its player back', (tester) async {
    await _open(tester);
    Finder playing(String id) => find.descendant(
      of: find.byWidgetPredicate((w) => w is VideoPage && w.video.id == id),
      matching: find.byType(VideoPlayer),
    );
    expect(playing('v1'), findsWidgets);
    await tester.flingFrom(const Offset(300, 300), const Offset(-200, 0), 900);
    await _settle(tester);
    await _settle(tester);
    expect(playing('v1'), findsNothing);
    expect(playing('v2'), findsWidgets);
    // Coming back plays it again.
    await tester.flingFrom(const Offset(150, 300), const Offset(200, 0), 900);
    await _settle(tester);
    expect(_middle(tester), 'v1');
    expect(player.calls.last, startsWith('play '));
  });

  testWidgets('photos turn by tapping the sides', (tester) async {
    await _open(tester, photos: true);
    int shown() => tester
        .widgetList<Container>(
          find.descendant(
            of: find.byKey(const Key('photo_marks')),
            matching: find.byType(Container),
          ),
        )
        .toList()
        .indexWhere(
          (c) => (c.decoration! as BoxDecoration).color == Colors.white,
        );
    expect(shown(), 0);
    await tester.tapAt(const Offset(300, 300));
    await _settle(tester);
    expect(shown(), 1);
    await tester.tapAt(const Offset(90, 300));
    await _settle(tester);
    expect(shown(), 0);
    expect(_middle(tester), 'v1');
  });

  testWidgets('you can send a gift from under the video', (tester) async {
    await _open(tester);
    await tester.tap(find.byKey(const Key('action_gift')).hitTestable().first);
    await _settle(tester);
    expect(find.byType(BottomSheet), findsOneWidget);
  });
}
