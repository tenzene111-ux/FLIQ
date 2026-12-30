import 'dart:convert';
import 'dart:math' as math;

import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/auth/fliq_user.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/mirror/mirror_engine.dart';
import 'package:fliq_mobile/features/mirror/mirror_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:vector_math/vector_math_64.dart' show Vector3;

import '../../helpers/fake_server.dart';
import '../../helpers/in_memory_token_storage.dart';

Future<void> _settle(WidgetTester tester, [int n = 10]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// FLIQ MIRROR routes in front of the usual fake server. Test data only:
/// real spaces come from the server, with only what each visitor may see.
class _MirrorServer {
  final base = FakeFliqServer();
  final requests = <http.Request>[];
  bool mine = false;
  String template = 'gallery';
  http.Response? spaceError;

  http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  Map<String, dynamic> obj(
    String kind,
    String id,
    String title, {
    Map<String, dynamic>? open,
  }) => {
    'kind': kind,
    'id': id,
    'title': title,
    'subtitle': kind == 'community' ? '12 members' : '3 videos',
    'imageUrl': null,
    'open': open ?? (kind == 'video' ? {'videoId': id} : {}),
  };

  Map<String, dynamic> space() => {
    'owner': {'id': 'u2', 'username': 'noah', 'displayName': 'Noah'},
    'mine': mine,
    'enabled': true,
    'customised': true,
    'template': template,
    'theme': 'sunset',
    'title': "Noah's orbit",
    'welcome': 'Tap a planet to watch!',
    'objects': [
      obj('collection', 'c1', 'Street food'),
      obj('video', 'v1', 'Sunset run'),
      obj(
        'community',
        'g1',
        'Thimphu creators',
        open: {
          'conversationId': 'g1',
          'name': 'Thimphu creators',
          'joined': false,
        },
      ),
      obj('project', 'p1', 'Our music video', open: {'videoId': 'v9'}),
    ],
    if (mine) 'visits': 42,
    if (mine) 'taps': 7,
  };

  late final client = MockClient((r) async {
    final path = r.url.path.replaceFirst('/api', '');
    final mirror = path.startsWith('/mirror') || path.startsWith('/channels/');
    if (!mirror) {
      final copy = http.Request(r.method, r.url)
        ..headers.addAll(r.headers)
        ..bodyBytes = r.bodyBytes;
      return http.Response.fromStream(await base.client.send(copy));
    }
    requests.add(r);
    if (path == '/mirror/u/noah' && r.method == 'GET') {
      return spaceError ?? _json({'mirror': space()});
    }
    if (path.endsWith('/visit') || path.endsWith('/tap'))
      return _json({'counted': true});
    if (path == '/mirror/u/noah/collections/c1') {
      return _json({
        'collection': {
          'id': 'c1',
          'name': 'Street food',
          'videos': [
            {'id': 'v5', 'caption': 'Momos', 'thumbnailUrl': null},
          ],
        },
      });
    }
    if (path == '/channels/g1/join') return _json({'joined': true});
    if (path == '/mirror/me') {
      final body = r.body.isEmpty
          ? <String, dynamic>{}
          : (jsonDecode(r.body) as Map).cast<String, dynamic>();
      return _json({
        'settings': {
          'enabled': true,
          'template': body['template'] ?? 'gallery',
          'theme': body['theme'] ?? 'violet',
          'title': null,
          'welcome': null,
          'items': body['items'] ?? [],
        },
        'options': [
          {'kind': 'video', 'id': 'v1', 'title': 'Sunset run'},
          {
            'kind': 'collection',
            'id': 'c1',
            'title': 'Street food',
            'subtitle': '3 saved',
          },
          {
            'kind': 'community',
            'id': 'g1',
            'title': 'Thimphu creators',
            'subtitle': '12 members',
          },
        ],
        'stats': {'visits': 42, 'taps': 7},
        'templates': ['gallery', 'studio', 'garden', 'orbit'],
        'themes': ['violet', 'ocean', 'sunset', 'forest', 'gold', 'mono'],
      });
    }
    return _json({'error': 'Not found'}, 404);
  });

  Iterable<http.Request> hits(String method, Pattern p) =>
      requests.where((r) => r.method == method && r.url.path.contains(p));
}

Widget _wrap(_MirrorServer server, Widget home, {bool reduceMotion = false}) {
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
    child: MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(800, 600),
          disableAnimations: reduceMotion,
        ),
        child: home,
      ),
    ),
  );
}

/// Scrolls [key] fully into view, then taps it.
Future<void> _tapIn(WidgetTester tester, Key key) async {
  await tester.scrollUntilVisible(
    find.byKey(key),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.ensureVisible(find.byKey(key));
  await tester.pump();
  await tester.tap(find.byKey(key));
  await tester.pump();
}

void main() {
  setUp(() => MirrorScreen.prefer2D = null);

  group('the 3D engine', () {
    test('every template places everything, with the centrepiece first', () {
      for (final t in ['gallery', 'studio', 'garden', 'orbit']) {
        for (final n in [1, 5, 16]) {
          final p = layout(t, n);
          expect(p, hasLength(n), reason: '$t with $n');
          expect(
            p.first.width,
            greaterThan(p.length > 1 ? p[1].width : 0),
            reason: '$t centrepiece is biggest',
          );
          for (final x in p) {
            expect(
              math.sqrt(x.x * x.x + x.z * x.z),
              lessThanOrEqualTo(spaceRadius(t) * 1.42),
            );
          }
        }
      }
    });

    test('from the start, the centrepiece is in view and faces you', () {
      for (final t in ['gallery', 'studio', 'garden', 'orbit']) {
        final drawn = projectAll(
          layout(t, 6),
          startCamera(t),
          const Size(400, 800),
        );
        expect(drawn.map((d) => d.index), contains(0), reason: t);
      }
    });

    test(
      'things behind you or turned away are not drawn, and far ones draw first',
      () {
        const behind = Placement(
          x: 0,
          y: 0,
          z: -600,
          rotY: 0,
          width: 100,
          height: 100,
        );
        const away = Placement(
          x: 0,
          y: 0,
          z: 400,
          rotY: math.pi,
          width: 100,
          height: 100,
        );
        const near = Placement(
          x: 0,
          y: 0,
          z: 200,
          rotY: 0,
          width: 100,
          height: 100,
        );
        const far = Placement(
          x: 50,
          y: 0,
          z: 900,
          rotY: 0,
          width: 100,
          height: 100,
        );
        final drawn = projectAll(
          [behind, away, near, far],
          const MirrorCamera(),
          const Size(400, 800),
        );
        expect(drawn.map((d) => d.index).toList(), [3, 2]);
      },
    );

    test('walking stays inside the space, and going to something faces it', () {
      final cam = const MirrorCamera().walk(5000, limit: 600);
      expect(math.sqrt(cam.x * cam.x + cam.z * cam.z), closeTo(600, 0.01));
      final p = layout('gallery', 8)[3];
      final at = standInFront(p, 650);
      final drawn = projectAll([p], at, const Size(400, 800));
      expect(drawn, hasLength(1));
      final centre = projectPoint(
        Vector3(p.x, p.y, p.z),
        at,
        const Size(400, 800),
      )!;
      expect(centre.dx, closeTo(200, 2));
      expect(turnBetween(3, -3), closeTo(2 * math.pi - 6, 1e-9));
    });
  });

  testWidgets(
    'a visitor explores in 3D, goes closer, then opens a collection',
    (tester) async {
      final s = _MirrorServer();
      await tester.pumpWidget(_wrap(s, const MirrorScreen(username: 'noah')));
      await _settle(tester);
      expect(find.text("Noah's orbit"), findsOneWidget);
      expect(find.text('Tap a planet to watch!'), findsOneWidget);
      expect(find.byKey(const Key('mirror_3d')), findsOneWidget);
      expect(find.byKey(const Key('mirror_obj_c1')), findsOneWidget);
      expect(s.hits('POST', '/visit'), hasLength(1));
      expect(find.byKey(const Key('mirror_edit')), findsNothing);
      // First tap goes closer, the second opens it.
      await tester.tap(
        find.byKey(const Key('mirror_obj_c1')),
        warnIfMissed: false,
      );
      await _settle(tester, 8);
      expect(find.text('Street food'), findsWidgets);
      await tester.tap(
        find.byKey(const Key('mirror_obj_c1')),
        warnIfMissed: false,
      );
      await _settle(tester);
      expect(s.hits('POST', '/tap'), hasLength(1));
      expect(s.hits('GET', '/collections/c1'), hasLength(1));
      expect(find.byKey(const Key('mirror_coll_v5')), findsOneWidget);
    },
  );

  testWidgets('dragging looks around and walks; arrows tour the space', (
    tester,
  ) async {
    final s = _MirrorServer();
    await tester.pumpWidget(_wrap(s, const MirrorScreen(username: 'noah')));
    await _settle(tester);
    await tester.drag(
      find.byKey(const Key('mirror_3d')),
      const Offset(-300, 0),
    );
    await _settle(tester, 2);
    await tester.drag(find.byKey(const Key('mirror_3d')), const Offset(0, 200));
    await _settle(tester, 2);
    await tester.tap(find.byKey(const Key('mirror_next')));
    await _settle(tester, 8);
    await tester.tap(find.byKey(const Key('mirror_next')));
    await _settle(tester, 8);
    // Still a working space, no errors while moving.
    expect(find.byKey(const Key('mirror_3d')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the simple 2D view lists everything, and joins a community to open it',
    (tester) async {
      final s = _MirrorServer();
      await tester.pumpWidget(_wrap(s, const MirrorScreen(username: 'noah')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('mirror_toggle')));
      await _settle(tester);
      expect(find.byKey(const Key('mirror_2d')), findsOneWidget);
      expect(find.byKey(const Key('mirror_flat_v1')), findsOneWidget);
      await _tapIn(tester, const Key('mirror_flat_g1'));
      await _settle(tester);
      expect(s.hits('POST', '/channels/g1/join'), hasLength(1));
    },
  );

  testWidgets('phones set to reduce motion start in the 2D view', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        _MirrorServer(),
        const MirrorScreen(username: 'noah'),
        reduceMotion: true,
      ),
    );
    await _settle(tester);
    expect(find.byKey(const Key('mirror_2d')), findsOneWidget);
    expect(find.byKey(const Key('mirror_3d')), findsNothing);
  });

  testWidgets('a private or turned-off space says why', (tester) async {
    final s = _MirrorServer()
      ..spaceError = http.Response(
        jsonEncode({
          'error': 'This account is private. Follow them to visit their space.',
        }),
        403,
        headers: {'content-type': 'application/json'},
      );
    await tester.pumpWidget(_wrap(s, const MirrorScreen(username: 'noah')));
    await _settle(tester);
    expect(find.textContaining('This account is private'), findsOneWidget);
  });

  testWidgets('creators see their numbers and customise their space', (
    tester,
  ) async {
    final s = _MirrorServer()..mine = true;
    await tester.pumpWidget(_wrap(s, const MirrorScreen(username: 'noah')));
    await _settle(tester);
    expect(find.textContaining('42 visits'), findsOneWidget);
    expect(s.hits('POST', '/visit'), isEmpty);
    await tester.tap(find.byKey(const Key('mirror_edit')));
    await _settle(tester);
    expect(find.text('42 visits · 7 things opened'), findsOneWidget);
    await tester.tap(find.byKey(const Key('mirror_tpl_orbit')));
    await tester.pump();
    await _tapIn(tester, const Key('mirror_theme_ocean'));
    for (final k in ['mirror_opt_c1', 'mirror_opt_v1', 'mirror_opt_g1']) {
      await _tapIn(tester, Key(k));
    }
    await _tapIn(tester, const Key('mirror_save'));
    await _settle(tester);
    final put = jsonDecode(s.hits('PUT', '/mirror/me').single.body) as Map;
    expect(put['template'], 'orbit');
    expect(put['theme'], 'ocean');
    expect(put['items'], [
      {'kind': 'collection', 'id': 'c1'},
      {'kind': 'video', 'id': 'v1'},
      {'kind': 'community', 'id': 'g1'},
    ]);
    // Back on the space, reloaded.
    expect(s.hits('GET', '/mirror/u/noah').length, greaterThanOrEqualTo(2));
  });
}
