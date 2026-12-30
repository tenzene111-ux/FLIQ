import 'dart:convert';

import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/models/video.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/collections/favorite_folders.dart';
import 'package:fliq_mobile/features/feed/poll_sticker.dart';
import 'package:fliq_mobile/features/profile/qr_screen.dart';
import 'package:fliq_mobile/features/settings/screen_time.dart';
import 'package:fliq_mobile/features/settings/settings_pages.dart';
import 'package:fliq_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_server.dart';
import '../helpers/in_memory_token_storage.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

ApiClient _client(FakeFliqServer s, InMemoryTokenStorage storage) => ApiClient(
  baseUrl: 'http://test/api',
  tokenStorage: storage,
  client: s.client,
);

Future<FakeFliqServer> _pumpApp(WidgetTester tester, FakeFliqServer s) async {
  final storage = InMemoryTokenStorage('tok-1');
  await tester.pumpWidget(
    FliqApp(tokenStorage: storage, apiClient: _client(s, storage)),
  );
  await _settle(tester);
  return s;
}

/// Shows [child] with the app's data services, signed in as alice.
Future<FakeFliqServer> _pumpPage(WidgetTester tester, Widget child) async {
  final s = FakeFliqServer();
  final storage = InMemoryTokenStorage('tok-1');
  final client = _client(s, storage);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: client),
        Provider<FliqApi>(create: (_) => FliqApi(client)),
      ],
      child: MaterialApp(home: child),
    ),
  );
  await _settle(tester);
  return s;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('poll stickers', () {
    testWidgets('viewers vote once and see the results', (tester) async {
      final server = FakeFliqServer()
        ..poll = {
          'id': 'p1',
          'kind': 'poll',
          'question': 'Tea or coffee?',
          'options': ['Tea', 'Coffee'],
          'counts': [3, 1],
          'myVote': null,
        };
      await _pumpApp(tester, server);
      expect(find.text('Tea or coffee?'), findsWidgets);
      await tester.tap(find.byKey(const Key('poll_option_1')).first);
      await _settle(tester);
      final votes = server.hits('POST', '/videos/v1/poll');
      expect(votes, hasLength(1));
      expect(jsonDecode(votes.first.body), {'option': 1});
      // Results show as percentages once you've voted (3 + 2 = 5 votes).
      expect(find.textContaining('40%'), findsWidgets);
    });

    testWidgets('creators write a poll in the editor', (tester) async {
      VideoPoll? made;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) => TextButton(
              onPressed: () async => made = await showPollEditor(c),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('poll_question')),
        'Best momo?',
      );
      await tester.enterText(
        find.byKey(const Key('poll_option_input_0')),
        'Beef',
      );
      await tester.enterText(
        find.byKey(const Key('poll_option_input_1')),
        'Veg',
      );
      await tester.tap(find.byKey(const Key('poll_add_option')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('poll_option_input_2')),
        'Cheese',
      );
      await tester.tap(find.byKey(const Key('poll_done')));
      await tester.pumpAndSettle();
      expect(made?.question, 'Best momo?');
      expect(made?.options, ['Beef', 'Veg', 'Cheese']);
      expect(made?.toJson(), {
        'kind': 'poll',
        'question': 'Best momo?',
        'options': ['Beef', 'Veg', 'Cheese'],
      });
    });
  });

  group('favorites folders', () {
    testWidgets('make a folder and put a video in it', (tester) async {
      late FakeFliqServer server;
      server = await _pumpPage(
        tester,
        Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              onPressed: () => showAddToFolder(c, 'v2'),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('folder_new')));
      await _settle(tester);
      await tester.enterText(find.byKey(const Key('folder_name')), 'Recipes');
      await tester.tap(find.byKey(const Key('folder_create')));
      await _settle(tester);
      expect(server.folders.values.single.name, 'Recipes');
      expect(server.folders.values.single.videos, {'v2'});
    });

    testWidgets('the folders page lists folders and opens one', (tester) async {
      final server = await _pumpPage(tester, const FavoriteFoldersScreen());
      // Nothing yet: then one folder appears after a refresh.
      server.folders['f9'] = (name: 'Dance', videos: {'v1', 'v3'});
      await tester.pumpWidget(const SizedBox());
      await _settle(tester);
      final s2 = await _pumpPageWith(
        tester,
        server,
        const FavoriteFoldersScreen(),
      );
      expect(find.text('Dance'), findsOneWidget);
      await tester.tap(find.byKey(const Key('open_folder_f9')));
      await _settle(tester);
      expect(s2.hits('GET', '/collections/f9'), hasLength(1));
    });
  });

  testWidgets('profile QR code holds the profile link', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: ProfileQrScreen(username: 'alice', displayName: 'Alice'),
      ),
    );
    await _settle(tester);
    final qr = tester.widget<QrImageView>(
      find.byKey(const Key('profile_qr_code')),
    );
    expect(qr.size, 220);
    expect(find.textContaining('@alice'), findsWidgets);
    expect(profileLink('alice'), endsWith('/profile/alice'));
  });

  group('switch accounts', () {
    test('keeps accounts and switches without a password', () async {
      final server = FakeFliqServer();
      server.otherAccounts['tok-bob'] = userJson(id: 'id-bob', username: 'bob');
      final storage = InMemoryTokenStorage('tok-1');
      final auth = AuthState(
        repository: AuthRepository(
          apiClient: _client(server, storage),
          tokenStorage: storage,
        ),
      );
      await auth.bootstrap();
      expect(auth.user?.username, 'alice');
      expect(auth.accounts.map((a) => a.username), ['alice']);

      // Add bob: alice stays saved, then bob signs in.
      await auth.addAccount();
      expect(auth.status, AuthStatus.unauthenticated);
      await storage.saveToken('tok-bob');
      await auth.bootstrap();
      expect(auth.user?.username, 'bob');
      expect(auth.accounts.map((a) => a.username).toSet(), {'alice', 'bob'});

      // Switch back to alice with one tap.
      final alice = auth.otherAccounts.single;
      expect(await auth.switchTo(alice), isTrue);
      expect(auth.user?.username, 'alice');
      expect(await storage.readToken(), 'tok-1');

      // An ended session is removed with a clear message.
      server.otherAccounts.clear();
      final bob = auth.otherAccounts.single;
      expect(await auth.switchTo(bob), isFalse);
      expect(auth.error, contains('@bob'));
      expect(auth.accounts.map((a) => a.username), isNot(contains('bob')));
    });

    test('signing out removes that account from the list', () async {
      final server = FakeFliqServer();
      final storage = InMemoryTokenStorage('tok-1');
      final auth = AuthState(
        repository: AuthRepository(
          apiClient: _client(server, storage),
          tokenStorage: storage,
        ),
      );
      await auth.bootstrap();
      await auth.logout();
      expect(auth.accounts, isEmpty);
    });
  });

  testWidgets('comment filters save the words', (tester) async {
    final server = await _pumpPage(tester, const CommentFiltersScreen());
    await tester.enterText(
      find.byKey(const Key('comment_filter_input')),
      'spam',
    );
    await tester.tap(find.byKey(const Key('comment_filter_add')));
    await _settle(tester);
    expect(server.settings['commentFilters'], jsonEncode(['spam']));
    expect(find.widgetWithText(InputChip, 'spam'), findsOneWidget);
    tester.widget<InputChip>(find.byType(InputChip)).onDeleted!();
    await _settle(tester);
    expect(server.settings['commentFilters'], '[]');
  });

  group('screen time', () {
    test('reminds once a day at the limit and after long sessions', () async {
      final alerts = <ScreenTimeAlert>[];
      final st = ScreenTime(tick: const Duration(hours: 1))
        ..onAlert = alerts.add;
      await st.start();
      await st.setDailyLimit(30);
      await st.setBreakEvery(20);
      await st.addSeconds(19 * 60);
      expect(alerts, isEmpty);
      await st.addSeconds(60);
      expect(alerts, [ScreenTimeAlert.takeBreak]);
      await st.addSeconds(10 * 60);
      expect(alerts, [ScreenTimeAlert.takeBreak, ScreenTimeAlert.dailyLimit]);
      await st.addSeconds(5 * 60);
      expect(
        alerts.where((a) => a == ScreenTimeAlert.dailyLimit),
        hasLength(1),
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('st_limit'), 30);
      expect(prefs.getInt('st_used'), 35 * 60);
      st.dispose();
    });

    testWidgets('settings page sets the daily limit', (tester) async {
      final st = ScreenTime(tick: const Duration(hours: 1));
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: st,
          child: const MaterialApp(home: ScreenTimeScreen()),
        ),
      );
      await tester.tap(find.byKey(const Key('screen_time_limit')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('screen_time_option_60')));
      await tester.pumpAndSettle();
      expect(st.dailyLimit, 60);
      expect(find.text('1 hour'), findsOneWidget);
    });
  });
}

Future<FakeFliqServer> _pumpPageWith(
  WidgetTester tester,
  FakeFliqServer s,
  Widget child,
) async {
  final storage = InMemoryTokenStorage('tok-1');
  final client = _client(s, storage);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: client),
        Provider<FliqApi>(create: (_) => FliqApi(client)),
      ],
      child: MaterialApp(home: child),
    ),
  );
  await _settle(tester);
  return s;
}
