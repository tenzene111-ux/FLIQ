import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/feed/format.dart';
import 'package:fliq_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/in_memory_token_storage.dart';

// Images and videos can't load in widget tests; these checks cover everything around them.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  test('counts are shortened like the website', () {
    expect(formatCount(999), '999');
    expect(formatCount(1200), '1.2K');
    expect(formatCount(1000), '1K');
    expect(formatCount(25300), '25K');
    expect(formatCount(1500000), '1.5M');
  });

  testWidgets(
    'signed-in users land on the feed, can like, comment and open their profile',
    (tester) async {
      // Tall enough for the profile's rows above its videos.
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final server = FakeFliqServer();
      final storage = InMemoryTokenStorage('tok-1');
      await tester.pumpWidget(
        FliqApp(
          tokenStorage: storage,
          apiClient: ApiClient(
            baseUrl: 'http://test/api',
            tokenStorage: storage,
            client: server.client,
          ),
        ),
      );
      await _settle(tester);

      // Feed
      expect(find.text('For You'), findsOneWidget);
      // The next video, also Bob's, already stands at the side.
      expect(find.text('@bob'), findsWidgets);
      expect(find.text('Caption v1'), findsOneWidget);
      expect(
        server.hits('GET', '/videos/feed').first.url.queryParameters['tab'],
        'foryou',
      );

      // Like
      await tester.tap(find.bySemanticsLabel(RegExp(r'^Like')).first);
      await _settle(tester);
      expect(server.hits('POST', '/videos/v1/like'), hasLength(1));
      expect(find.text('6'), findsOneWidget);

      // Comment
      await tester.tap(find.bySemanticsLabel(RegExp(r'^Comments')).first);
      await _settle(tester);
      expect(find.text('Be the first to comment'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('comment_input')),
        'Nice one',
      );
      await tester.tap(find.byKey(const Key('comment_send')));
      await _settle(tester);
      expect(find.text('Nice one'), findsOneWidget);
      expect(server.hits('POST', '/videos/v1/comments'), hasLength(1));
      Navigator.of(tester.element(find.text('Nice one'))).pop();
      await _settle(tester);

      // Own profile with sign out
      await tester.tap(find.byKey(const Key('profile_tab')));
      await _settle(tester);
      expect(find.text('@alice'), findsOneWidget);
      expect(find.text('Followers'), findsOneWidget);
      expect(
        find.text('1.2K'),
        findsNWidgets(2),
      ); // view counts on the two grid videos
      await tester.tap(find.byKey(const Key('settings_button')));
      await _settle(tester);
      await tester.scrollUntilVisible(
        find.byKey(const Key('settings_sign_out')),
        300,
        scrollable: find.descendant(
          of: find.byKey(const Key('settings_list')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.ensureVisible(find.byKey(const Key('settings_sign_out')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_sign_out')));
      await _settle(tester);
      expect(find.byKey(const Key('login_submit_button')), findsOneWidget);
      expect(await storage.readToken(), isNull);
    },
  );

  testWidgets('deleting the account from Settings signs out', (tester) async {
    final server = FakeFliqServer();
    final storage = InMemoryTokenStorage('tok-1');
    await tester.pumpWidget(
      FliqApp(
        tokenStorage: storage,
        apiClient: ApiClient(
          baseUrl: 'http://test/api',
          tokenStorage: storage,
          client: server.client,
        ),
      ),
    );
    await _settle(tester);
    await tester.tap(find.byKey(const Key('profile_tab')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('settings_button')));
    await _settle(tester);
    expect(find.text('Edit Profile'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('delete_account')),
      300,
      scrollable: find.descendant(
        of: find.byKey(const Key('settings_list')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.ensureVisible(find.byKey(const Key('delete_account')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('delete_account')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('confirm_delete_account')));
    await _settle(tester);
    expect(server.hits('DELETE', '/users/me'), hasLength(1));
    expect(find.byKey(const Key('login_submit_button')), findsOneWidget);
    expect(await storage.readToken(), isNull);
  });

  testWidgets("following someone from their profile", (tester) async {
    final server = FakeFliqServer();
    final storage = InMemoryTokenStorage('tok-1');
    await tester.pumpWidget(
      FliqApp(
        tokenStorage: storage,
        apiClient: ApiClient(
          baseUrl: 'http://test/api',
          tokenStorage: storage,
          client: server.client,
        ),
      ),
    );
    await _settle(tester);
    await tester.tap(find.text('@bob').first);
    await _settle(tester);
    expect(find.text('Follow'), findsOneWidget);
    await tester.tap(find.byKey(const Key('follow_button')));
    await _settle(tester);
    expect(find.text('Following'), findsWidgets);
    expect(server.hits('POST', '/users/bob/follow'), hasLength(1));
    expect(find.text('11'), findsOneWidget); // followers went 10 -> 11
  });
}
