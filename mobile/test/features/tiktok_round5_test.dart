import 'dart:convert';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/models/family.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/core/ui/fliq_theme.dart';
import 'package:fliq_mobile/features/family/family_guard.dart';
import 'package:fliq_mobile/features/family/family_pair_screens.dart';
import 'package:fliq_mobile/features/family/family_screen.dart';
import 'package:fliq_mobile/features/home/home_screen.dart';
import 'package:fliq_mobile/features/live/screen_share.dart';
import 'package:fliq_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_server.dart';
import '../helpers/fake_video_player.dart';
import '../helpers/in_memory_token_storage.dart';

// Family Pairing, and sharing the screen in a LIVE.

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

ApiClient _client(FakeFliqServer server) => ApiClient(
  baseUrl: 'http://test/api',
  tokenStorage: InMemoryTokenStorage('tok-1'),
  client: server.client,
);

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.pump();
  await tester.tap(find.byKey(Key(key)));
  await _settle(tester);
}

Map<String, dynamic> _body(FakeFliqServer s, String method, String path) =>
    jsonDecode(s.hits(method, path).last.body) as Map<String, dynamic>;

Map<String, dynamic> _parent(
  Map<String, dynamic> rules, {
  List<Map<String, dynamic>>? days,
}) => {
  'parent': {
    'user': userJson(id: 'id-mum', username: 'mum'),
    'rules': rules,
    'days': days ?? [],
  },
  'teens': [],
};

Map<String, dynamic> _teens(Map<String, dynamic> rules, {String? askedAt}) => {
  'parent': null,
  'teens': [
    {
      'user': userJson(id: 'id-kid', username: 'kid'),
      'rules': rules,
      'days': [
        {'day': dayKey(DateTime.now()), 'seconds': 2700},
      ],
      'followers': 12,
      'following': 30,
      'askedAt': askedAt,
    },
  ],
};

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the rules', () {
    FamilyRules rules(Map<String, dynamic> j) => FamilyRules.fromJson(j);
    DateTime at(int hour, [int minute = 0]) =>
        DateTime(2026, 12, 28, hour, minute);

    test('time away can run past midnight', () {
      final r = rules({'awayFrom': 21 * 60, 'awayTo': 7 * 60});
      expect(r.lockAt(at(20, 59), 0), isNull);
      expect(r.lockAt(at(21), 0), FamilyLock.timeAway);
      expect(r.lockAt(at(3), 0), FamilyLock.timeAway);
      expect(r.lockAt(at(7), 0), isNull);
      final day = rules({'awayFrom': 9 * 60, 'awayTo': 15 * 60});
      expect(day.lockAt(at(12), 0), FamilyLock.timeAway);
      expect(day.lockAt(at(22), 0), isNull);
    });

    test('daily limit, more time, and the end of pairing', () {
      final r = rules({'dailyMinutes': 60});
      expect(r.lockAt(at(12), 3599), isNull);
      expect(r.lockAt(at(12), 3600), FamilyLock.dailyLimit);
      final more = rules({
        'dailyMinutes': 60,
        'openUntil': at(12, 15).toIso8601String(),
      });
      expect(more.lockAt(at(12), 9999), isNull);
      expect(more.lockAt(at(12, 15), 9999), FamilyLock.dailyLimit);
      final left = rules({
        'dailyMinutes': 60,
        'endsAt': at(12).toIso8601String(),
      });
      expect(left.lockAt(at(11), 9999), FamilyLock.dailyLimit);
      expect(left.lockAt(at(12), 9999), isNull);
    });

    test("only a parent's QR counts as a code", () {
      expect(familyCodeFromQr('fliq-family:ABCD2345'), 'ABCD2345');
      expect(familyCodeFromQr('https://fliqapp.app/profile/bob'), isNull);
    });
  });

  group('the time limit on the phone', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    var now = DateTime(2026, 12, 28, 12);
    setUp(() => now = DateTime(2026, 12, 28, 12));

    FamilyGuard guard(FakeFliqServer s) {
      final g = FamilyGuard(
        FliqApi(_client(s)),
        clock: () => now,
        tick: const Duration(days: 1),
      );
      addTearDown(g.dispose);
      return g;
    }

    test('warns, closes, and opens again when the parent gives time', () async {
      final server = FakeFliqServer()
        ..family = _parent(
          {'dailyMinutes': 30},
          days: [
            {'day': '2026-12-28', 'seconds': 24 * 60},
          ],
        );
      final g = guard(server);
      var warned = 0;
      g.onWarning = () => warned++;
      await g.watch('u1');
      expect((g.lock, warned), (null, 0));
      await g.count(60);
      await g.count(60);
      expect((g.lock, warned), (null, 1));
      expect(_body(server, 'POST', '/family/usage'), {
        'day': '2026-12-28',
        'seconds': 60,
      });
      await g.count(240);
      expect(g.lock, FamilyLock.dailyLimit);
      expect(g.usedToday, 1800);

      // Time on the lock screen isn't time on FLIQ.
      await g.count(30);
      expect(g.usedToday, 1800);

      (server.family['parent'] as Map)['rules'] = {
        'dailyMinutes': 30,
        'openUntil': now.add(const Duration(minutes: 15)).toIso8601String(),
      };
      await g.count(30);
      expect(g.lock, isNull);

      now = DateTime(2026, 12, 29, 8);
      await g.count(30);
      expect((g.lock, g.usedToday), (null, 30));
    });

    test('still counts with no internet and after a restart', () async {
      final server = FakeFliqServer()..family = _parent({'dailyMinutes': 10});
      final first = guard(server);
      await first.watch('u1');
      server.family = {}; // the server now answers with nonsense
      await first.count(600);
      expect(first.lock, FamilyLock.dailyLimit);

      final second = guard(server);
      await second.watch('u1');
      expect(second.lock, FamilyLock.dailyLimit);
      // Someone else on the same phone isn't held to it.
      server.family = {'parent': null, 'teens': []};
      await second.watch('u2');
      expect(second.lock, isNull);
    });
  });

  group('in the app', () {
    testWidgets('a lock screen covers the app, and more time opens it', (
      tester,
    ) async {
      _phone(tester);
      FakeVideoPlayer.install();
      final server = FakeFliqServer()
        ..family = _parent(
          {'dailyMinutes': 30},
          days: [
            {'day': dayKey(DateTime.now()), 'seconds': 1790},
          ],
        );
      await tester.pumpWidget(
        FliqApp(
          tokenStorage: InMemoryTokenStorage('tok-1'),
          apiClient: _client(server),
        ),
      );
      await _settle(tester);
      expect(find.byType(HomeScreen), findsOneWidget);
      final context = tester.element(find.byType(HomeScreen));
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const Text('something open')),
      );
      await _settle(tester);
      await tester.pump(const Duration(seconds: 30));
      await _settle(tester);
      expect(find.byKey(const Key('family_lock')), findsOneWidget);
      expect(find.text('something open'), findsNothing);
      expect(find.byType(HomeScreen), findsNothing);

      await _tap(tester, 'family_ask');
      expect(find.textContaining('Asked.'), findsOneWidget);
      expect(server.hits('POST', '/family/ask'), hasLength(1));

      ((server.family['parent'] as Map)['rules'] as Map)['openUntil'] =
          DateTime.now().add(const Duration(minutes: 15)).toIso8601String();
      await tester.pump(const Duration(seconds: 30));
      await _settle(tester);
      expect(find.byType(HomeScreen), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    Future<void> open(WidgetTester tester, FakeFliqServer server) async {
      _phone(tester);
      await tester.pumpWidget(
        Provider<FliqApi>(
          create: (_) => FliqApi(_client(server)),
          child: MaterialApp(
            theme: FliqTheme.dark(),
            home: const FamilyScreen(),
          ),
        ),
      );
      await _settle(tester);
    }

    testWidgets('the parent shows a code until the teen is paired', (
      tester,
    ) async {
      final server = FakeFliqServer();
      await open(tester, server);
      await _tap(tester, 'family_i_am_parent');
      expect(find.text('ABCD 2345'), findsOneWidget);
      server.family = _teens({});
      await tester.pump(const Duration(seconds: 4));
      await _settle(tester);
      expect(find.byKey(const Key('family_teen_kid')), findsOneWidget);
      expect(find.text('45 min today'), findsOneWidget);
    });

    testWidgets('the teen sees what it means, agrees, and can leave', (
      tester,
    ) async {
      final server = FakeFliqServer();
      await open(tester, server);
      await _tap(tester, 'family_i_am_teen');
      Future<void> enter(String code) async {
        await tester.enterText(
          find.byKey(const Key('family_code_field')),
          code,
        );
        await _tap(tester, 'family_code_next');
      }

      await enter('WRONG');
      expect(find.textContaining('wrong or has run out'), findsOneWidget);
      await enter('ABCD2345');
      expect(find.text('Is Mum your parent?'), findsOneWidget);
      expect(server.hits('POST', '/family/join'), isEmpty);
      await _tap(tester, 'family_agree');
      expect(find.text('Paired with Mum'), findsOneWidget);

      await _tap(tester, 'family_leave');
      await _tap(tester, 'family_leave_yes');
      expect(find.textContaining('You left.'), findsOneWidget);
      await _tap(tester, 'family_stay');
      expect(find.byKey(const Key('family_leave')), findsOneWidget);
    });

    testWidgets('the parent changes the rules', (tester) async {
      final server = FakeFliqServer()
        ..family = _teens(
          <String, dynamic>{},
          askedAt: DateTime.now().toIso8601String(),
        );
      await open(tester, server);
      expect(find.text('Asking for more time'), findsOneWidget);
      await _tap(tester, 'family_teen_kid');
      Map<String, dynamic> sent() => _body(server, 'PATCH', '/family/teens/kid');

      await _tap(tester, 'family_more_30');
      expect(_body(server, 'POST', '/more'), {'minutes': 30});
      await _tap(tester, 'family_limit');
      await _tap(tester, 'family_option_60');
      expect(sent(), {'dailyMinutes': 60});
      expect(find.text('1 h'), findsWidgets);

      await _tap(tester, 'family_away');
      await tester.tap(find.text('OK'));
      await _settle(tester);
      await tester.tap(find.text('OK'));
      await _settle(tester);
      expect(sent(), {'awayFrom': 1260, 'awayTo': 420});
      await _tap(tester, 'family_away');
      expect(sent(), {'awayFrom': null, 'awayTo': null});

      await _tap(tester, 'family_search');
      expect(sent(), {'searchOff': true});
      await _tap(tester, 'family_messages');
      await _tap(tester, 'family_option_none');
      expect(sent(), {'messagesFrom': 'none'});
      await _tap(tester, 'family_private');
      expect(sent(), {'privateOnly': true});

      await _tap(tester, 'family_add_word');
      await tester.enterText(
        find.byKey(const Key('family_word_field')),
        'diet',
      );
      await _tap(tester, 'family_word_add');
      expect(sent(), {
        'words': ['diet'],
      });

      await _tap(tester, 'family_end');
      await _tap(tester, 'family_end_yes');
      expect(server.hits('DELETE', '/family/teens/kid'), hasLength(1));
      expect(find.byKey(const Key('family_i_am_parent')), findsOneWidget);
    });
  });

  group('sharing the screen', () {
    test('a phone screen shows whole, a camera fills the space', () {
      expect(showsWhole(null), isFalse);
      expect(showsWhole(9 / 16), isFalse);
      expect(showsWhole(3 / 4), isFalse);
      expect(showsWhole(9 / 20), isTrue);
      expect(showsWhole(16 / 9), isTrue);
      expect(isScreenSource(VideoSourceType.videoSourceCamera), isFalse);
      expect(isScreenSource(VideoSourceType.videoSourceScreen), isTrue);
    });

    testWidgets('asks first, saying what viewers will see', (tester) async {
      bool? answer;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) => TextButton(
              onPressed: () async => answer = await confirmScreenShare(c),
              child: const Text('share'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('share'));
      await _settle(tester);
      expect(find.textContaining('passwords'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await _settle(tester);
      expect(answer, isFalse);
      await tester.tap(find.text('share'));
      await _settle(tester);
      await _tap(tester, 'share_screen_yes');
      expect(answer, isTrue);
    });
  });
}
