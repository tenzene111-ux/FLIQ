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
  testWidgets('tabs read Following, For You, Friends; For You is first open', (
    tester,
  ) async {
    final server = FakeFliqServer();
    await tester.pumpWidget(_app(server, InMemoryTokenStorage('tok-1')));
    await _settle(tester);

    final following = tester.getCenter(find.byKey(const Key('tab_following')));
    final forYou = tester.getCenter(find.byKey(const Key('tab_foryou')));
    final friends = tester.getCenter(find.byKey(const Key('tab_friends')));
    expect(following.dx < forYou.dx && forYou.dx < friends.dx, isTrue);
    expect(find.byKey(const Key('feed_bell')), findsNothing);

    final feeds = server.requests
        .where((r) => r.url.path.endsWith('/feed'))
        .map((r) => r.url.queryParameters['tab'])
        .toList();
    expect(feeds.first, 'foryou');
  });

  testWidgets('search in the tab bar finds people and sounds', (tester) async {
    final server = FakeFliqServer();
    await tester.pumpWidget(_app(server, InMemoryTokenStorage('tok-1')));
    await _settle(tester);

    await tester.tap(find.byKey(const Key('discover_tab')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('discover_search')));
    await _settle(tester);
    await tester.enterText(find.byKey(const Key('search_field')), 'song');
    await tester.pump(const Duration(milliseconds: 600));
    await _settle(tester);
    expect(find.text('Sounds'), findsOneWidget);
    expect(find.text('Summer song'), findsOneWidget);
  });

  testWidgets('swiping LIVE right-to-left opens LIVE', (tester) async {
    final server = FakeFliqServer();
    await tester.pumpWidget(_app(server, InMemoryTokenStorage('tok-1')));
    await _settle(tester);

    await tester.drag(
      find.byKey(const Key('feed_live')),
      const Offset(-120, 0),
    );
    await _settle(tester);
    expect(server.hits('GET', '/live'), isNotEmpty);
  });
}
