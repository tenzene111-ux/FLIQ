import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/in_memory_token_storage.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Widget _app(FakeFliqServer server, InMemoryTokenStorage storage) => FliqApp(
  tokenStorage: storage,
  apiClient: ApiClient(
    baseUrl: 'http://test/api',
    tokenStorage: storage,
    client: server.client,
  ),
);

void main() {
  testWidgets(
    'Discover shows the challenge, hashtags, creators and categories',
    (tester) async {
      final server = FakeFliqServer();
      await tester.pumpWidget(_app(server, InMemoryTokenStorage('tok-1')));
      await _settle(tester);
      expect(server.hits('GET', '/api/discover'), isEmpty);

      await tester.tap(find.byKey(const Key('discover_tab')));
      await _settle(tester);
      expect(find.text('Join the challenge'), findsOneWidget);
      final list = find
          .descendant(
            of: find.byKey(const Key('discover_list')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('#fliq'),
        200,
        scrollable: list,
      );
      expect(find.text('22M views'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('645'), 200, scrollable: list);
      await tester.scrollUntilVisible(
        find.text('Music'),
        200,
        scrollable: list,
      );
      await tester.scrollUntilVisible(
        find.text('#fliq'),
        -200,
        scrollable: list,
      );
      await _settle(tester);
      await tester.tap(find.text('#fliq'));
      await _settle(tester);
      expect(server.hits('GET', '/hashtags/fliq'), hasLength(1));
    },
  );

  testWidgets('searching finds people and videos', (tester) async {
    final server = FakeFliqServer();
    await tester.pumpWidget(_app(server, InMemoryTokenStorage('tok-1')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('discover_tab')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('discover_search')));
    await _settle(tester);
    await tester.enterText(find.byKey(const Key('search_field')), 'bob');
    await tester.pump(const Duration(milliseconds: 400));
    await _settle(tester);
    expect(find.text('People'), findsOneWidget);
    expect(find.text('Videos'), findsOneWidget);
    expect(server.hits('GET', '/search'), hasLength(1));
  });

  testWidgets('saving and reposting from the feed', (tester) async {
    final server = FakeFliqServer();
    await tester.pumpWidget(_app(server, InMemoryTokenStorage('tok-1')));
    await _settle(tester);
    await tester.tap(find.bySemanticsLabel(RegExp(r'^Save')).first);
    await _settle(tester);
    expect(server.hits('POST', '/videos/v1/save'), hasLength(1));
    // The "Saved" note sits over the buttons for a moment.
    await tester.pump(const Duration(seconds: 5));
    await _settle(tester);
    await tester.tap(find.bySemanticsLabel(RegExp(r'^More')).first);
    await _settle(tester);
    await tester.ensureVisible(find.byKey(const Key('more_repost')));
    await tester.tap(find.byKey(const Key('more_repost')));
    await _settle(tester);
    expect(server.hits('POST', '/videos/v1/repost'), hasLength(1));
  });

  testWidgets('your profile has Saved and other tabs', (tester) async {
    // Tall enough for the profile's rows above its videos.
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final server = FakeFliqServer();
    await tester.pumpWidget(_app(server, InMemoryTokenStorage('tok-1')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('profile_tab')));
    await _settle(tester);
    expect(find.byKey(const Key('edit_profile_button')), findsOneWidget);
    await tester.tap(find.byKey(const Key('profile_tab_saved')));
    await _settle(tester);
    expect(
      server
          .hits('GET', '/users/alice/videos')
          .where((r) => r.url.queryParameters['tab'] == 'saved'),
      hasLength(1),
    );
    await tester.tap(find.byKey(const Key('profile_tab_drafts')));
    await _settle(tester);
    expect(find.text('No drafts'), findsOneWidget);
  });
}
