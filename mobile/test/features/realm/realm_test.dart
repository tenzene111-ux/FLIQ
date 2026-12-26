import 'dart:convert';
import 'dart:math' as math;

import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/auth/fliq_user.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/mirror/mirror_engine.dart';
import 'package:fliq_mobile/features/realm/realm_editor_screen.dart';
import 'package:fliq_mobile/features/realm/realm_list_screen.dart';
import 'package:fliq_mobile/features/realm/realm_play_screen.dart';
import 'package:fliq_mobile/features/realm/realm_world.dart';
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

Map<String, dynamic> _user(String id, String name) => {
  'id': id,
  'username': name,
  'displayName': name[0].toUpperCase() + name.substring(1),
};

/// A pretend REALM server: one world, its objects, scores and players.
class _RealmServer {
  final base = FakeFliqServer();
  final requests = <http.Request>[];
  String role = 'owner';
  bool ai = true;
  int freeLeft = 2;
  int points = 0;
  final done = <String>{};
  http.Response? joinError;
  String status = 'draft';
  List<Map<String, dynamic>> objects = [
    {'id': 'o1', 'type': 'tree', 'x': 300, 'z': 200},
    {'id': 'o2', 'type': 'star', 'x': 0, 'z': -420},
    {'id': 'o3', 'type': 'coin', 'x': 0, 'z': -60},
    {
      'id': 'o4',
      'type': 'quiz',
      'x': 60,
      'z': -440,
      'question': 'Capital of Bhutan?',
      'options': ['Paro', 'Thimphu'],
      'answer': 1,
    },
    {'id': 'o5', 'type': 'sign', 'x': -60, 'z': -440, 'label': 'Welcome!'},
  ];

  http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  Map<String, dynamic> realm() => {
    'code': 'abc12345',
    'title': 'Lantern Island',
    'description': 'Find the stars',
    'template': 'island',
    'theme': 'ocean',
    'status': status,
    'visibility': 'public',
    'plays': 3,
    'playersNow': 1,
    'aiMade': true,
    'activities': ['collect', 'quiz'],
    'owner': _user('u1', 'alice'),
    'role': role,
    'version': 1,
    'maxPlayers': 12,
    'objects': [
      for (final o in objects)
        role == 'player' ? (Map.of(o)..remove('answer')) : o,
    ],
    'done': done.toList(),
    'myPoints': points,
    'leaderboard': [
      {'user': _user('u1', 'alice'), 'points': points},
    ],
    'members': role == 'player'
        ? null
        : [
            {'user': _user('u3', 'ava'), 'role': 'editor'},
          ],
  };

  Map<String, dynamic> body(http.Request r) => r.body.isEmpty
      ? <String, dynamic>{}
      : (jsonDecode(r.body) as Map).cast<String, dynamic>();

  Iterable<http.Request> hits(String method, String path) => requests.where(
    (r) => r.method == method && r.url.path.replaceFirst('/api', '') == path,
  );

  late final client = MockClient((r) async {
    final path = r.url.path.replaceFirst('/api', '');
    if (!path.startsWith('/realm')) {
      final copy = http.Request(r.method, r.url)
        ..headers.addAll(r.headers)
        ..bodyBytes = r.bodyBytes;
      return http.Response.fromStream(await base.client.send(copy));
    }
    requests.add(r);
    if (path == '/realm/options') {
      return _json({
        'ai': ai,
        'freeAiLeft': freeLeft,
        'aiCoinPrice': 1,
        'limits': {'radius': 900, 'reach': 180, 'objects': 40},
      });
    }
    if (path == '/realm/discover' || path == '/realm/mine') {
      return _json({
        'realms': [realm()..['status'] = 'published'],
      });
    }
    if (path == '/realm/generate') {
      return _json({
        'realm': realm(),
        'ai': ai,
        'note': ai ? null : 'Made with the simple builder.',
        'freeLeft': 1,
      }, 201);
    }
    const w = '/realm/w/abc12345';
    if (path == w && r.method == 'GET') return _json({'realm': realm()});
    if (path == w && r.method == 'PUT') {
      final b = body(r);
      if (b['objects'] != null) {
        objects = (b['objects'] as List).cast<Map<String, dynamic>>();
      }
      return _json({'realm': realm()});
    }
    if (path == '$w/publish') {
      status = body(r)['publish'] == true ? 'published' : 'draft';
      return _json({'realm': realm()});
    }
    if (path == '$w/join') {
      return joinError ??
          _json({
            'spawn': {'x': 0, 'z': -500, 'yaw': 0},
            'realm': realm(),
          });
    }
    if (path == '$w/state') {
      final b = body(r);
      return _json({
        'you': {'x': b['x'], 'z': b['z'], 'corrected': false},
        'players': [
          {'user': _user('u2', 'noah'), 'x': 40, 'z': -300, 'yaw': 0},
        ],
        'events': [
          {
            'id': 'e1',
            'kind': 'chat',
            'text': 'hi all',
            'user': _user('u2', 'noah'),
            'at': '2026-12-25T06:00:00Z',
          },
        ],
        'leaderboard': [
          {'user': _user('u1', 'alice'), 'points': points},
        ],
        'version': 1,
        'now': '2026-12-25T06:00:01Z',
      });
    }
    if (path == '$w/act') {
      final b = body(r);
      final id = b['objectId'] as String;
      if (id == 'o4') {
        if (b['answer'] != 1) return _json({'result': 'wrong', 'points': 0});
        points += 3;
        done.add(id);
        return _json({'result': 'correct', 'points': 3});
      }
      if (done.contains(id)) return _json({'result': 'already', 'points': 0});
      done.add(id);
      points += 1;
      return _json({'result': 'collected', 'points': 1});
    }
    if (path == '$w/chat') return _json({'id': 'e2'}, 201);
    if (path == '$w/leave' || path == '$w/report') return _json({'ok': true});
    return _json({'error': 'Not found'}, 404);
  });
}

Widget _wrap(_RealmServer server, Widget home) {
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

Future<void> _tall(WidgetTester tester) async {
  tester.view.physicalSize = const Size(900, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Leaves the screen so its timers stop.
Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUp(() {
    RealmPlayScreen.prefer2D = null;
    RealmPlayScreen.tick = const Duration(milliseconds: 300);
  });

  group('world maths', () {
    test('map points go back to the same place, and stay inside', () {
      const size = Size(400, 400);
      final p = realmToMap(250, -300, size, 900);
      final (x, z) = realmFromMap(p, size, 900);
      expect(x, closeTo(250, 0.01));
      expect(z, closeTo(-300, 0.01));
      final (fx, fz) = realmFromMap(const Offset(400, 0), size, 900);
      expect(math.sqrt(fx * fx + fz * fz), closeTo(900, 0.01));
    });

    test('walking to something stops a little in front, facing it', () {
      final c = realmApproach(const MirrorCamera(z: -500), 0, 0, 110);
      expect(c.z, closeTo(-110, 0.01));
      expect(c.yaw, closeTo(0, 0.001));
    });

    test('things face the camera, and stars float', () {
      const cam = MirrorCamera(yaw: 0.7);
      final tree = realmPlace(0, 0, 'tree', cam);
      final star = realmPlace(0, 0, 'star', cam);
      expect(tree.rotY, 0.7);
      expect(tree.y + tree.height / 2, closeTo(kGround, 0.01));
      expect(star.y + star.height / 2, lessThan(kGround));
    });

    test('a thing in front of the start is drawn, one behind is not', () {
      const cam = MirrorCamera(z: -500);
      final front = realmPlace(0, 0, 'tree', cam);
      final behind = realmPlace(0, -1300, 'tree', cam);
      final drawn = projectAll(
        [front, behind],
        realmEye(cam),
        const Size(400, 800),
      );
      expect(drawn.map((d) => d.index), [0]);
    });
  });

  testWidgets('making a world from a sentence opens it to build', (
    tester,
  ) async {
    await _tall(tester);
    final s = _RealmServer();
    await tester.pumpWidget(_wrap(s, const RealmListScreen()));
    await _settle(tester);
    expect(find.byKey(const Key('realm_card_abc12345')), findsOneWidget);
    await tester.tap(find.byKey(const Key('realm_new')));
    await _settle(tester);
    expect(find.textContaining('2 free AI setups left today'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('realm_prompt')),
      'A treasure hunt on an island',
    );
    await tester.tap(find.byKey(const Key('realm_make_tpl_island')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('realm_make')));
    await _settle(tester, 15);
    final gen = s.hits('POST', '/realm/generate').single;
    expect(s.body(gen)['prompt'], 'A treasure hunt on an island');
    expect(s.body(gen)['template'], 'island');
    expect(find.text('Build your world'), findsOneWidget);
    expect(find.byKey(const Key('realm_edit_obj_o2')), findsOneWidget);
    expect(
      find.text('Set up with AI. Everything can be changed.'),
      findsOneWidget,
    );
  });

  testWidgets('after the free AI setups, a coin can pay for another', (
    tester,
  ) async {
    await _tall(tester);
    final s = _RealmServer()..freeLeft = 0;
    await tester.pumpWidget(_wrap(s, const RealmCreateScreen()));
    await _settle(tester);
    expect(find.textContaining("used today's free AI setups"), findsOneWidget);
    await tester.tap(find.byKey(const Key('realm_use_coin')));
    await tester.enterText(find.byKey(const Key('realm_prompt')), 'Space race');
    await tester.tap(find.byKey(const Key('realm_make')));
    await _settle(tester);
    expect(s.body(s.hits('POST', '/realm/generate').single)['useCoin'], true);
  });

  testWidgets('the creator adds a quiz board, saves and publishes', (
    tester,
  ) async {
    await _tall(tester);
    final s = _RealmServer();
    await tester.pumpWidget(
      _wrap(s, const RealmEditorScreen(code: 'abc12345')),
    );
    await _settle(tester);
    await tester.tap(find.byKey(const Key('realm_add')));
    await _settle(tester);
    await tester.scrollUntilVisible(
      find.byKey(const Key('realm_add_quiz')),
      100,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.byKey(const Key('realm_add_quiz')));
    await _settle(tester);
    await tester.scrollUntilVisible(
      find.byKey(const Key('realm_q_o6')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(find.byKey(const Key('realm_q_o6')), '2 + 2?');
    await tester.enterText(find.byKey(const Key('realm_opt_o6_0')), '3');
    await tester.enterText(find.byKey(const Key('realm_opt_o6_1')), '4');
    await tester.tap(find.byKey(const Key('realm_right_o6_1')));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.byKey(const Key('realm_save')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('realm_save')));
    await _settle(tester);
    final put = s.body(s.hits('PUT', '/realm/w/abc12345').single);
    final quiz = (put['objects'] as List).cast<Map>().firstWhere(
      (o) => o['id'] == 'o6',
    );
    expect(quiz['question'], '2 + 2?');
    expect(quiz['options'], ['3', '4']);
    expect(quiz['answer'], 1);
    expect(put['visibility'], 'public');
    await tester.scrollUntilVisible(
      find.byKey(const Key('realm_publish')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('realm_publish')));
    await _settle(tester);
    expect(
      s.body(s.hits('POST', '/realm/w/abc12345/publish').single)['publish'],
      true,
    );
    expect(find.text('Anyone can find it in Discover'), findsOneWidget);
  });

  testWidgets("editors can change the world but not who can enter", (
    tester,
  ) async {
    await _tall(tester);
    final s = _RealmServer()..role = 'editor';
    await tester.pumpWidget(
      _wrap(s, const RealmEditorScreen(code: 'abc12345')),
    );
    await _settle(tester);
    expect(find.byKey(const Key('realm_add')), findsOneWidget);
    expect(find.byKey(const Key('realm_vis_public')), findsNothing);
    expect(find.byKey(const Key('realm_publish')), findsNothing);
    expect(find.byKey(const Key('realm_delete')), findsNothing);
  });

  testWidgets('in the 2D map, players collect stars, answer quizzes and chat', (
    tester,
  ) async {
    await _tall(tester);
    RealmPlayScreen.prefer2D = true;
    final s = _RealmServer()
      ..role = 'player'
      ..status = 'published';
    await tester.pumpWidget(_wrap(s, const RealmPlayScreen(code: 'abc12345')));
    await _settle(tester);
    expect(find.byKey(const Key('realm_2d')), findsOneWidget);
    expect(find.text('2 here'), findsOneWidget);
    expect(find.textContaining('hi all', findRichText: true), findsOneWidget);
    expect(find.text('0 / 2 found'), findsOneWidget);

    // The star is right by the start: tapping it collects it.
    await tester.tap(find.byKey(const Key('realm_map_o2')));
    await _settle(tester);
    expect(
      s.body(s.hits('POST', '/realm/w/abc12345/act').single)['objectId'],
      'o2',
    );
    expect(find.text('1 pts'), findsOneWidget);
    expect(find.byKey(const Key('realm_map_o2')), findsNothing);
    expect(find.text('1 / 2 found'), findsOneWidget);

    // The coin is further away: you walk there first, then collect it.
    await tester.tap(find.byKey(const Key('realm_map_o3')));
    await _settle(tester, 20);
    final acts = s.hits('POST', '/realm/w/abc12345/act').toList();
    expect(s.body(acts.last)['objectId'], 'o3');
    final lastState = s.body(s.hits('POST', '/realm/w/abc12345/state').last);
    expect((lastState['z'] as num).toDouble(), greaterThan(-300));
    expect(find.text('2 pts'), findsOneWidget);

    // Quiz: the answer goes to the server, which knows the right one.
    await tester.tap(find.byKey(const Key('realm_map_o4')));
    await _settle(tester, 20);
    await tester.tap(find.byKey(const Key('realm_answer_1')));
    await _settle(tester);
    expect(s.body(s.hits('POST', '/realm/w/abc12345/act').last)['answer'], 1);
    expect(find.text('5 pts'), findsOneWidget);

    await tester.tap(find.byKey(const Key('realm_chat')));
    await _settle(tester);
    await tester.enterText(find.byKey(const Key('realm_chat_field')), 'hello');
    await tester.tap(find.byKey(const Key('realm_chat_send')));
    await _settle(tester);
    expect(
      s.body(s.hits('POST', '/realm/w/abc12345/chat').single)['text'],
      'hello',
    );
    expect(find.byKey(const Key('realm_report')), findsOneWidget);
    expect(find.byKey(const Key('realm_edit')), findsNothing);
    await _close(tester);
    expect(s.hits('POST', '/realm/w/abc12345/leave'), isNotEmpty);
  });

  testWidgets('in 3D, dragging walks and other players are drawn', (
    tester,
  ) async {
    await _tall(tester);
    final s = _RealmServer()
      ..role = 'player'
      ..status = 'published';
    await tester.pumpWidget(_wrap(s, const RealmPlayScreen(code: 'abc12345')));
    await _settle(tester);
    expect(find.byKey(const Key('realm_3d')), findsOneWidget);
    expect(find.byKey(const Key('realm_player_noah')), findsOneWidget);
    expect(find.byKey(const Key('realm_obj_o2')), findsOneWidget);
    for (var i = 0; i < 10; i++) {
      await tester.drag(find.byKey(const Key('realm_3d')), const Offset(0, 40));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await _settle(tester, 6);
    final z =
        (s.body(s.hits('POST', '/realm/w/abc12345/state').last)['z'] as num)
            .toDouble();
    expect(z, greaterThan(-500));
    await tester.tap(find.byKey(const Key('realm_toggle')));
    await _settle(tester, 3);
    expect(find.byKey(const Key('realm_2d')), findsOneWidget);
    await _close(tester);
  });

  testWidgets('worlds you may not enter say why', (tester) async {
    final s = _RealmServer()
      ..joinError = http.Response(
        jsonEncode({
          'error': 'Only the creator\'s followers can enter this world.',
        }),
        403,
        headers: {'content-type': 'application/json'},
      );
    await tester.pumpWidget(_wrap(s, const RealmPlayScreen(code: 'abc12345')));
    await _settle(tester);
    expect(find.byKey(const Key('realm_error')), findsOneWidget);
    expect(find.textContaining('followers'), findsOneWidget);
    await _close(tester);
  });
}
