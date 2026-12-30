import 'dart:convert';

import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/feed/video_page.dart';
import 'package:fliq_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/fake_video_player.dart';
import '../../helpers/in_memory_token_storage.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// The post filling the screen.
String _shown(WidgetTester tester) => tester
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

  testWidgets('swiping up goes to the next video, down goes back', (
    tester,
  ) async {
    await _open(tester);
    expect(_shown(tester), 'v1');
    await tester.flingFrom(const Offset(195, 400), const Offset(0, -300), 1200);
    await _settle(tester);
    expect(_shown(tester), 'v2');
    // It starts by itself, and only this one is left on the screen.
    expect(player.calls.last, startsWith('play '));
    expect(find.byType(VideoPage), findsOneWidget);
    await tester.flingFrom(const Offset(195, 200), const Offset(0, 300), 1200);
    await _settle(tester);
    expect(_shown(tester), 'v1');
  });

  testWidgets('pulling down on the first video loads new ones', (tester) async {
    final server = await _open(tester);
    final before = server.hits('GET', '/videos/feed').length;
    await tester.dragFrom(const Offset(195, 200), const Offset(0, 420));
    await _settle(tester);
    expect(server.hits('GET', '/videos/feed').length, greaterThan(before));
    expect(_shown(tester), 'v1');
  });

  testWidgets('the panel stands above the tab bar on a small phone', (
    tester,
  ) async {
    await _open(tester);
    tester.view.physicalSize = const Size(1080, 1920);
    await _settle(tester);
    final panel = tester.getRect(find.byKey(const Key('action_gift')));
    final bar = tester.getRect(find.byKey(const Key('create_button')));
    expect(panel.bottom, lessThan(bar.top));
    expect(tester.takeException(), isNull);
  });

  testWidgets('photos turn by tapping the sides or swiping', (tester) async {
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
    await tester.flingFrom(const Offset(300, 300), const Offset(-250, 0), 900);
    await _settle(tester);
    expect(shown(), 1);
    expect(_shown(tester), 'v1');
  });

  testWidgets('you can send a gift from the panel', (tester) async {
    await _open(tester);
    await tester.tap(find.byKey(const Key('action_gift')).hitTestable().first);
    await _settle(tester);
    expect(find.byType(BottomSheet), findsOneWidget);
  });
}
