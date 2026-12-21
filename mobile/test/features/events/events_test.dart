import 'dart:convert';

import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/auth/fliq_user.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/links/deep_links.dart';
import 'package:fliq_mobile/core/models/event.dart';
import 'package:fliq_mobile/core/models/inbox.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/events/event_editor_screen.dart';
import 'package:fliq_mobile/features/events/event_interact_sheet.dart';
import 'package:fliq_mobile/features/events/event_screen.dart';
import 'package:fliq_mobile/features/events/events_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/in_memory_token_storage.dart';

Future<void> _settle(WidgetTester tester, [int n = 10]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Map<String, dynamic> _room(
  String id, {
  String name = 'Main stage',
  bool live = false,
  bool canStart = false,
}) => {
  'id': id,
  'name': name,
  'kind': 'video',
  'host': userJson(id: 'id-bob', username: 'bob'),
  'live': live,
  'liveStreamId': live ? 'ls-$id' : null,
  'viewerCount': live ? 12 : 0,
  'replay': null,
  'replayVideoId': null,
  'canStart': canStart,
};

/// FLIQ EVENTVERSE routes in front of the usual fake server.
class _EventServer {
  final base = FakeFliqServer();
  final requests = <http.Request>[];
  int ticket = 0;
  String registration = 'open';
  String? myStatus;
  bool canManage = false;
  bool canWatch = false;
  String? role;
  int coins = 100;
  final polls = <Map<String, dynamic>>[];
  final questions = <Map<String, dynamic>>[];
  final list = <Map<String, dynamic>>[];

  http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  Map<String, dynamic> view() => {
    'event': {
      'code': 'EVT12345',
      'title': 'Launch party',
      'description': 'Music and Q&A',
      'category': 'Music',
      'startsAt': DateTime.now()
          .add(const Duration(hours: 2))
          .toUtc()
          .toIso8601String(),
      'endsAt': null,
      'status': 'upcoming',
      'visibility': 'public',
      'registration': registration,
      'capacity': 100,
      'spotsLeft': 90,
      'registered': 10,
      'ticketCoins': ticket,
      'audienceSpeak': true,
      'questionsReview': false,
      'replayAccess': 'attendees',
      'hasChat': true,
      'link': 'https://fliqapp.app/e/EVT12345',
      'owner': userJson(id: 'id-bob', username: 'bob'),
      'rooms': [_room('r1'), _room('r2', name: 'Backstage', live: true)],
      'crew': [],
    },
    'me': {
      'role': role,
      'registration': myStatus == null
          ? null
          : {'status': myStatus, 'paidCoins': ticket},
      'canWatch': canWatch,
      'watchReason': canWatch ? null : 'Register to watch.',
      'canManage': canManage,
      'chatId': myStatus == 'registered' ? 'c1' : null,
      'crewInvite': null,
    },
  };

  Map<String, dynamic> live() => {
    'polls': polls,
    'questions': questions,
    'canManage': canManage,
    'sentForReview': false,
  };

  late final client = MockClient((r) async {
    final path = r.url.path.replaceFirst('/api', '');
    if (!path.startsWith('/eventverse')) {
      final copy = http.Request(r.method, r.url)
        ..headers.addAll(r.headers)
        ..bodyBytes = r.bodyBytes;
      return http.Response.fromStream(await base.client.send(copy));
    }
    requests.add(r);
    final body = r.body.isEmpty
        ? <String, dynamic>{}
        : (jsonDecode(r.body) as Map).cast<String, dynamic>();
    if (path == '/eventverse' && r.method == 'GET') {
      return _json({'events': list});
    }
    if (path == '/eventverse' && r.method == 'POST') {
      return _json(view(), 201);
    }
    if (path == '/eventverse/EVT12345' && r.method == 'GET') {
      return _json(view());
    }
    if (path == '/eventverse/EVT12345/register' && r.method == 'POST') {
      if (ticket > coins) {
        return _json({'error': 'You need $ticket coins.'}, 402);
      }
      coins -= ticket;
      myStatus = registration == 'approval' ? 'pending' : 'registered';
      canWatch = myStatus == 'registered';
      return _json(view());
    }
    if (path == '/eventverse/EVT12345/register' && r.method == 'DELETE') {
      myStatus = 'cancelled';
      canWatch = false;
      return _json(view());
    }
    if (path == '/eventverse/EVT12345/live') return _json(live());
    final vote = RegExp(r'/polls/(\w+)/vote$').firstMatch(path);
    if (vote != null) {
      final p = polls.firstWhere((x) => x['id'] == vote.group(1));
      final i = body['option'] as int;
      final counts = (p['counts'] as List).cast<int>().toList();
      counts[i]++;
      p['counts'] = counts;
      p['total'] = (p['total'] as int) + 1;
      p['myVote'] = i;
      return _json(live());
    }
    if (path == '/eventverse/EVT12345/questions' && r.method == 'POST') {
      questions.add({
        'id': 'q${questions.length + 1}',
        'text': body['text'],
        'status': 'visible',
        'upvotes': 0,
        'upvoted': false,
        'mine': true,
        'anonymous': body['anonymous'] == true,
        'user': body['anonymous'] == true
            ? null
            : userJson(id: 'u1', username: 'alice'),
      });
      return _json(live(), 201);
    }
    final up = RegExp(r'/questions/(\w+)/upvote$').firstMatch(path);
    if (up != null) {
      final q = questions.firstWhere((x) => x['id'] == up.group(1));
      q['upvotes'] = (q['upvotes'] as int) + 1;
      q['upvoted'] = true;
      return _json(live());
    }
    if (path == '/eventverse/EVT12345/polls' && r.method == 'POST') {
      polls.add({
        'id': 'p${polls.length + 1}',
        'question': body['question'],
        'options': body['options'],
        'status': 'open',
        'counts': List.filled((body['options'] as List).length, 0),
        'total': 0,
        'myVote': null,
      });
      return _json(live(), 201);
    }
    return _json({'error': 'Not found'}, 404);
  });

  Iterable<http.Request> hits(String method, Pattern p) =>
      requests.where((r) => r.method == method && r.url.path.contains(p));
}

Widget _wrap(_EventServer server, Widget home) {
  final storage = InMemoryTokenStorage('tok-1');
  final client = ApiClient(
    baseUrl: 'http://test/api',
    tokenStorage: storage,
    client: server.client,
  );
  final auth = AuthState(
    repository: AuthRepository(apiClient: client, tokenStorage: storage),
  )..user = FliqUser(id: 'u1', username: 'alice', displayName: 'Alice');
  return MultiProvider(
    providers: [
      Provider<FliqApi>.value(value: FliqApi(client)),
      ChangeNotifierProvider<AuthState>.value(value: auth),
    ],
    child: MaterialApp(home: home),
  );
}

void main() {
  group('links and notifications', () {
    test('fliqapp.app/e/CODE opens the event, with its secret key', () {
      final t = parseFliqLink(
        Uri.parse('https://fliqapp.app/e/EVT12345?k=abc123'),
      );
      expect(t, isA<EventLink>());
      expect((t as EventLink).code, 'EVT12345');
      expect(t.key, 'abc123');
    });

    test('an event notification opens the event and hides the code', () {
      final n = FliqNotification.fromJson({
        'id': 'n1',
        'type': 'event',
        'actor': userJson(id: 'id-bob', username: 'bob'),
        'commentText': 'is live now: Launch party [e:EVT12345]',
        'isRead': false,
        'createdAt': '2026-12-21T10:00:00Z',
      });
      expect(n.eventCode, 'EVT12345');
      expect(n.sentence, isNot(contains('[e:')));
      expect(n.sentence, contains('Launch party'));
    });

    test('a LIVE room knows its event, rooms and cameras', () {
      final c = EventRoomContext.fromJson({
        'code': 'EVT12345',
        'title': 'Launch party',
        'roomId': 'r1',
        'roomName': 'Main stage',
        'rooms': [
          {'id': 'r1', 'name': 'Main stage', 'live': true, 'liveStreamId': 'a'},
          {'id': 'r2', 'name': 'Backstage', 'live': true, 'liveStreamId': 'b'},
        ],
        'cameras': [
          {'uid': 1, 'label': 'Main'},
          {'uid': 7, 'label': 'Drums cam'},
        ],
        'canManage': false,
      })!;
      expect(c.rooms.length, 2);
      expect(c.cameras.last.label, 'Drums cam');
      expect(EventRoomContext.fromJson(null), isNull);
    });
  });

  testWidgets('events list shows upcoming events', (tester) async {
    final s = _EventServer();
    s.list.add({
      'code': 'EVT12345',
      'title': 'Launch party',
      'category': 'Music',
      'startsAt': '2026-12-25T14:00:00Z',
      'status': 'upcoming',
      'ticketCoins': 0,
      'rooms': 2,
      'registered': 10,
      'owner': userJson(id: 'id-bob', username: 'bob'),
    });
    await tester.pumpWidget(_wrap(s, const EventsScreen()));
    await _settle(tester);
    expect(find.text('Launch party'), findsOneWidget);
    expect(find.byKey(const Key('events_new')), findsOneWidget);
  });

  testWidgets('free registration, then leave', (tester) async {
    final s = _EventServer();
    await tester.pumpWidget(_wrap(s, const EventScreen(code: 'EVT12345')));
    await _settle(tester);
    expect(find.text('Launch party'), findsWidgets);
    await tester.tap(find.byKey(const Key('event_register')));
    await _settle(tester);
    expect(s.hits('POST', '/register').length, 1);
    expect(s.myStatus, 'registered');
    expect(find.byKey(const Key('event_register')), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('event_leave')));
    await tester.tap(find.byKey(const Key('event_leave')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('event_leave_yes')));
    await _settle(tester);
    expect(s.hits('DELETE', '/register').length, 1);
  });

  testWidgets('a paid ticket asks first, then charges coins', (tester) async {
    final s = _EventServer()..ticket = 30;
    await tester.pumpWidget(_wrap(s, const EventScreen(code: 'EVT12345')));
    await _settle(tester);
    expect(find.textContaining('30 coins'), findsWidgets);
    await tester.tap(find.byKey(const Key('event_register')));
    await _settle(tester);
    expect(s.hits('POST', '/register'), isEmpty, reason: 'asks first');
    await tester.tap(find.byKey(const Key('event_buy_yes')));
    await _settle(tester);
    expect(s.coins, 70);
    expect(s.myStatus, 'registered');
  });

  testWidgets('not enough coins shows the reason', (tester) async {
    final s = _EventServer()
      ..ticket = 500
      ..coins = 10;
    await tester.pumpWidget(_wrap(s, const EventScreen(code: 'EVT12345')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('event_register')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('event_buy_yes')));
    await _settle(tester);
    expect(find.textContaining('You need 500 coins'), findsOneWidget);
    expect(s.myStatus, isNull);
  });

  testWidgets('watching before registering explains why', (tester) async {
    final s = _EventServer();
    await tester.pumpWidget(_wrap(s, const EventScreen(code: 'EVT12345')));
    await _settle(tester);
    await tester.ensureVisible(find.byKey(const Key('event_watch_r2')));
    await tester.tap(find.byKey(const Key('event_watch_r2')));
    await _settle(tester);
    expect(find.text('Register to watch.'), findsOneWidget);
  });

  testWidgets('approval events ask for a place', (tester) async {
    final s = _EventServer()..registration = 'approval';
    await tester.pumpWidget(_wrap(s, const EventScreen(code: 'EVT12345')));
    await _settle(tester);
    expect(find.text('Ask for a place'), findsOneWidget);
    await tester.tap(find.byKey(const Key('event_register')));
    await _settle(tester);
    expect(s.myStatus, 'pending');
  });

  testWidgets('registered people can watch a live room', (tester) async {
    final s = _EventServer()
      ..myStatus = 'registered'
      ..canWatch = true;
    await tester.pumpWidget(_wrap(s, const EventScreen(code: 'EVT12345')));
    await _settle(tester);
    await tester.ensureVisible(find.byKey(const Key('event_watch_r2')));
    expect(find.byKey(const Key('event_watch_r2')), findsOneWidget);
    expect(
      find.byKey(const Key('event_watch_r1')),
      findsNothing,
      reason: 'room 1 is not live',
    );
  });

  testWidgets('vote in a poll and ask a question', (tester) async {
    final s = _EventServer();
    s.polls.add({
      'id': 'p1',
      'question': 'Next song?',
      'options': ['Fast', 'Slow'],
      'status': 'open',
      'counts': [0, 0],
      'total': 0,
      'myVote': null,
    });
    await tester.pumpWidget(
      _wrap(
        s,
        const Scaffold(
          body: EventInteractSheet(code: 'EVT12345', inSheet: false),
        ),
      ),
    );
    await _settle(tester);
    expect(find.text('Next song?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('event_vote_p1_1')));
    await _settle(tester);
    expect(s.polls.first['myVote'], 1);
    await tester.enterText(
      find.byKey(const Key('event_ask_field')),
      'When is the replay?',
    );
    await tester.tap(find.byKey(const Key('event_ask_send')));
    await _settle(tester);
    expect(s.questions.single['text'], 'When is the replay?');
    expect(find.text('When is the replay?'), findsOneWidget);
  });

  testWidgets('moderators start a poll', (tester) async {
    final s = _EventServer()..canManage = true;
    await tester.pumpWidget(
      _wrap(
        s,
        const Scaffold(
          body: EventInteractSheet(code: 'EVT12345', inSheet: false),
        ),
      ),
    );
    await _settle(tester);
    await tester.tap(find.byKey(const Key('event_new_poll')));
    await _settle(tester);
    await tester.enterText(find.byKey(const Key('poll_question')), 'Encore?');
    await tester.enterText(find.byKey(const Key('poll_option_0')), 'Yes');
    await tester.enterText(find.byKey(const Key('poll_option_1')), 'No');
    await tester.pump();
    await tester.tap(find.byKey(const Key('poll_start')));
    await _settle(tester);
    expect(s.polls.single['question'], 'Encore?');
    expect(s.polls.single['options'], ['Yes', 'No']);
  });

  testWidgets('the editor needs a name, then creates the event', (
    tester,
  ) async {
    final s = _EventServer();
    await tester.pumpWidget(_wrap(s, const EventEditorScreen()));
    await _settle(tester);
    await tester.scrollUntilVisible(
      find.byKey(const Key('event_save')),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('event_save')));
    await _settle(tester);
    expect(find.text('Give your event a name.'), findsOneWidget);
    expect(s.hits('POST', '/eventverse'), isEmpty);
    await tester.scrollUntilVisible(
      find.byKey(const Key('event_title_field')),
      -400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.byKey(const Key('event_title_field')),
      'Launch party',
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('event_save')),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('event_save')));
    await _settle(tester);
    final post = s.hits('POST', '/eventverse').single;
    final body = jsonDecode(post.body) as Map;
    expect(body['title'], 'Launch party');
    expect((body['rooms'] as List), isNotEmpty);
  });
}
