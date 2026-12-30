import 'dart:convert';

import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/models/live.dart';
import 'package:fliq_mobile/core/models/live_fans.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/core/ui/fliq_theme.dart';
import 'package:fliq_mobile/features/live/fan_club.dart';
import 'package:fliq_mobile/features/live/gift_ranking.dart';
import 'package:fliq_mobile/features/live/live_room_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/in_memory_token_storage.dart';

final _bob = userJson(id: 'id-bob', username: 'bob');
final _maya = userJson(id: 'id-maya', username: 'maya');
const _rose = {'id': 'g1', 'name': 'Rose', 'emoji': '🌹', 'coinCost': 10};

Map<String, dynamic> _goal(int count) => {
  'description': 'Dance for 10 minutes',
  'items': [
    {'gift': _rose, 'target': 20, 'count': count},
  ],
  'reached': count >= 20,
};

Map<String, dynamic> _page({
  Map<String, dynamic>? me,
  bool isHost = false,
  String follow = 'none',
}) => {
  'club': {
    'name': 'Dragons',
    'enabled': true,
    'memberCount': 1,
    'host': _bob,
    'isHost': isHost,
  },
  'followStatus': follow,
  'joinGift': {
    'id': 'heart-me',
    'name': 'Heart Me',
    'emoji': '💗',
    'coinCost': 1,
  },
  'rules': {
    'watchPoints': 2,
    'watchMinutesPerDay': 30,
    'chatPoints': 5,
    'chatsPerDay': 5,
    'giftPointsPerCoin': 1,
    'pauseAfterDays': 7,
  },
  'me': me,
  'members': [
    {'user': _maya, 'level': 12, 'points': 7000, 'paused': false},
  ],
};

const _member = {
  'level': 2,
  'points': 150,
  'levelPoints': 100,
  'nextLevelPoints': 300,
  'paused': false,
  'today': {'watched': 4, 'comments': 2},
};

Widget _app(FakeFliqServer server, Widget home) {
  final storage = InMemoryTokenStorage('tok-1');
  final client = ApiClient(
    baseUrl: 'http://test/api',
    tokenStorage: storage,
    client: server.client,
  );
  return MultiProvider(
    providers: [
      Provider<FliqApi>(create: (_) => FliqApi(client)),
      ChangeNotifierProvider<AuthState>(
        create: (_) => AuthState(
          repository: AuthRepository(apiClient: client, tokenStorage: storage),
        ),
      ),
    ],
    child: MaterialApp(theme: FliqTheme.dark(), home: home),
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _open(
  WidgetTester tester,
  FakeFliqServer server, {
  bool isHost = false,
}) async {
  tester.view.physicalSize = const Size(400, 860);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final room = LiveRoom.fromJson({
    'id': 'live1',
    'title': 'Morning chat',
    'giftsEnabled': true,
    'videoProvider': 'cloudflare', // no camera in widget tests
    'user': _bob,
  });
  await tester.pumpWidget(
    _app(server, LiveRoomScreen(room: room, isHost: isHost)),
  );
  await _settle(tester);
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  setUpAll(() async {
    final font = FontLoader('Outfit');
    font.addFont(rootBundle.load('assets/fonts/Outfit-Regular.ttf'));
    await font.load();
  });

  testWidgets('viewers see the goal and send its gift from it', (tester) async {
    final server = FakeFliqServer()
      ..liveExtras = {
        'goal': _goal(5),
        'fanClub': {'name': 'Dragons', 'me': null},
      };
    await _open(tester, server);
    // The tube: the target at the top, what's been sent in the fill.
    final tube = find.byKey(const Key('live_goal_pill'));
    for (final t in ['20', '🌹', '5']) {
      expect(find.descendant(of: tube, matching: find.text(t)), findsOne);
    }

    await tester.tap(find.byKey(const Key('live_goal_pill')));
    await _settle(tester);
    expect(find.text('Dance for 10 minutes'), findsOneWidget);
    expect(find.text('5/20'), findsOneWidget);
    await tester.tap(find.byKey(const Key('goal_send_g1')));
    await _settle(tester);
    expect(server.hits('POST', '/live/live1/gifts'), hasLength(1));
    expect(find.text('6/20'), findsOneWidget);

    server.liveExtras = {'goal': _goal(20)};
    await tester.pump(const Duration(seconds: 3));
    await _settle(tester);
    expect(find.text('Goal reached!'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('the host sets a goal', (tester) async {
    final server = FakeFliqServer()..liveExtras = {'goal': null};
    await _open(tester, server, isHost: true);
    await tester.tap(find.text('Set a goal'));
    await _settle(tester);
    // Nothing picked yet.
    await tester.tap(find.byKey(const Key('save_goal')));
    await _settle(tester);
    expect(server.hits('PUT', '/live/live1/goal'), isEmpty);

    await tester.tap(find.byKey(const Key('goal_gift_g1')));
    await _settle(tester);
    await tester.enterText(find.byKey(const Key('goal_target_g1')), '25');
    await tester.enterText(
      find.byKey(const Key('goal_description')),
      'Sing a song',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('save_goal')));
    await _settle(tester);
    expect(jsonDecode(server.hits('PUT', '/live/live1/goal').single.body), {
      'description': 'Sing a song',
      'gifts': [
        {'giftId': 'g1', 'target': 25},
      ],
    });
    expect(find.byKey(const Key('save_goal')), findsNothing);
    await _close(tester);
  });

  testWidgets('a top gifter sees their own place', (tester) async {
    final top = giversFromJson([
      for (final name in ['maya', 'alice'])
        {'user': userJson(id: name, username: name), 'coins': 40},
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: TopGiftersPill(top: top, me: 'alice', onTap: () {}),
        ),
      ),
    );
    expect(find.text('#2 gifter'), findsOneWidget);
  });

  testWidgets('viewers open the gift ranking and see their place', (
    tester,
  ) async {
    final top = [
      {'user': _maya, 'coins': 1500},
      {'user': userJson(id: 'id-alice', username: 'alice'), 'coins': 40},
    ];
    final server = FakeFliqServer()
      ..liveExtras = {'topGifters': top}
      ..giftRanking = {
        'top': top,
        'me': {'rank': 2, 'coins': 40, 'toNext': 1461},
      };
    await _open(tester, server);
    await tester.tap(find.byKey(const Key('gift_ranking_pill')));
    await _settle(tester);
    expect(find.text('@maya'), findsOneWidget);
    expect(find.text('You · #2'), findsOneWidget);
    expect(find.text('1,461 coins to move up'), findsOneWidget);
    await tester.tap(find.text('Last 7 days'));
    await _settle(tester);
    expect(
      server.hits('GET', '/live/live1/ranking').last.url.query,
      'period=week',
    );
    await _close(tester);
  });

  testWidgets('joining the Fan Club follows and sends Heart Me', (
    tester,
  ) async {
    final server = FakeFliqServer()
      ..liveExtras = {
        'fanClub': {'name': 'Dragons', 'me': null},
      }
      ..fanClubPage = _page();
    await _open(tester, server);
    await tester.tap(find.text('Fan Club'));
    await _settle(tester);
    server.fanClubPage = _page(me: _member, follow: 'accepted');
    await tester.tap(find.text('Follow and join · 1 coin'));
    await _settle(tester);
    expect(server.hits('POST', '/users/bob/follow'), hasLength(1));
    expect(
      (jsonDecode(server.hits('POST', '/live/live1/gifts').single.body)
          as Map)['giftId'],
      'heart-me',
    );
    expect(find.text('150 / 300 points'), findsOneWidget);
    expect(find.text('4 of 30 today'), findsOneWidget);
    expect(find.text('2 of 5 today'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('chat shows badges, new members and the goal', (tester) async {
    final server = FakeFliqServer()
      ..liveExtras = {
        'fanClub': {
          'name': 'Dragons',
          'me': {'level': 2, 'paused': false},
        },
      }
      ..liveEvents.addAll([
        {
          'id': 'e1',
          'type': 'chat',
          'username': 'maya',
          'text': 'hello',
          'fanLevel': 12,
          'fanClub': 'Dragons',
        },
        {
          'id': 'e2',
          'type': 'fan',
          'username': 'kali',
          'text': 'joined Dragons',
          'fanLevel': 1,
          'fanClub': 'Dragons',
        },
        {
          'id': 'e3',
          'type': 'goal',
          'username': 'bob',
          'text': 'reached the LIVE goal! 🎉',
        },
        {'id': 'e4', 'type': 'chat', 'username': 'tom', 'text': 'hi'},
      ]);
    await _open(tester, server);
    expect(find.text('12  Dragons'), findsOneWidget); // maya's badge
    expect(find.text('1  Dragons'), findsOneWidget); // kali's
    expect(find.text('2  Dragons'), findsOneWidget); // mine, under the header
    expect(find.byType(FanBadge), findsNWidgets(3)); // none for tom or bob
    expect(find.textContaining('joined Dragons'), findsOneWidget);
    expect(find.textContaining('reached the LIVE goal'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('creators name their club and take someone out', (tester) async {
    final server = FakeFliqServer()..fanClubPage = _page(isHost: true);
    await tester.pumpWidget(
      _app(server, const MyFanClubsScreen(username: 'bob')),
    );
    await _settle(tester);
    expect(find.textContaining('None yet'), findsOneWidget);
    await tester.tap(find.byKey(const Key('own_fan_club')));
    await _settle(tester);
    expect(find.byKey(const Key('join_fan_club')), findsNothing);
    await tester.tap(find.byKey(const Key('rename_fan_club')));
    await _settle(tester);
    await tester.enterText(find.byKey(const Key('fan_club_name')), 'Tigers');
    await tester.tap(find.text('Save'));
    await _settle(tester);
    expect(jsonDecode(server.hits('PATCH', '/fan-club').single.body), {
      'name': 'Tigers',
    });
    await tester.tap(find.byTooltip('Remove @maya'));
    await _settle(tester);
    await tester.tap(find.text('Remove'));
    await _settle(tester);
    expect(server.hits('DELETE', '/fan-club/members/maya'), hasLength(1));
  });
}
