import 'dart:async';
import 'dart:convert';

import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/auth/fliq_user.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/location/spot_location.dart';
import 'package:fliq_mobile/core/models/inbox.dart';
import 'package:fliq_mobile/core/models/spot.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/spot/spot_ar_screen.dart';
import 'package:fliq_mobile/features/spot/spot_screen.dart';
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

/// The phone's location and compass, for tests.
class _Locator implements SpotLocator {
  SpotFix? fix = const SpotFix(lat: 27.4728, lng: 89.639, accuracyM: 8);
  SpotLocationException? problem;
  final headings = StreamController<double>.broadcast();
  int asks = 0;

  @override
  Future<SpotFix> current() async {
    asks++;
    if (problem != null) throw problem!;
    return fix!;
  }

  @override
  Future<void> openSettings() async {}

  @override
  Stream<double> heading() => headings.stream;
}

/// FLIQ SPOT routes in front of the usual fake server. Test data only: real
/// spots and their blurred positions come from the server.
class _SpotServer {
  final base = FakeFliqServer();
  final requests = <http.Request>[];
  bool approximate = false;
  bool found = false;
  bool canOpen = true;
  List<Map<String, dynamic>> mine = [];

  http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  Map<String, dynamic> spot({String code = 'SMOMO12', bool mineToo = false}) =>
      {
        'code': code,
        'kind': 'message',
        'mine': mineToo,
        'owner': {'id': 'u2', 'username': 'noah', 'displayName': 'Noah'},
        'lat': 27.4730,
        'lng': 89.6390,
        'radiusM': 50,
        'visibility': 'public',
        'expiresAt': null,
        'distance': 'under 100 m',
        'distanceM': 50,
        'bearing': 10,
        'canOpen': canOpen,
        'found': found,
        if (mineToo) 'finds': 4,
        'text': found || mineToo ? 'Best momos are behind this tower!' : null,
        'video': null,
      };

  Map<String, dynamic> body(http.Request r) => r.body.isEmpty
      ? <String, dynamic>{}
      : (jsonDecode(r.body) as Map).cast<String, dynamic>();

  late final client = MockClient((r) async {
    final path = r.url.path.replaceFirst('/api', '');
    if (!path.startsWith('/spot')) {
      final copy = http.Request(r.method, r.url)
        ..headers.addAll(r.headers)
        ..bodyBytes = r.bodyBytes;
      return http.Response.fromStream(await base.client.send(copy));
    }
    requests.add(r);
    final b = body(r);
    if (path == '/spot/settings') {
      if (r.method == 'PATCH' && b['approximate'] is bool) {
        approximate = b['approximate'] as bool;
      }
      return _json({
        'settings': {'approximate': approximate, 'peopleSpots': 'mutuals'},
      });
    }
    if (path == '/spot/mine') return _json({'spots': mine});
    if (path == '/spot/nearby') {
      return _json({
        'spots': [spot()],
        'approximate': approximate,
        'radiusM': approximate ? 3000 : 1500,
      });
    }
    if (path == '/spot' && r.method == 'POST') {
      if (b['visibility'] == 'people' && (b['people'] as List).first == 'ava') {
        return _json({
          'error': "You can only leave spots for people who follow each other with you (@ava doesn't).",
        }, 403);
      }
      return _json({
        'spot': spot(code: 'SNEW123', mineToo: true),
        'showsAt': DateTime.now()
            .add(const Duration(minutes: 30))
            .toIso8601String(),
      }, 201);
    }
    if (path == '/spot/SMOMO12' && r.method == 'GET') {
      return _json({'spot': spot()});
    }
    if (path == '/spot/SMOMO12/open') {
      found = true;
      return _json({'spot': spot()});
    }
    if (path == '/spot/SMOMO12/report') return _json({'reported': true});
    if (path == '/spot/SMINE12' && r.method == 'GET') {
      return _json({'spot': spot(code: 'SMINE12', mineToo: true)});
    }
    if (path == '/spot/SMINE12' && r.method == 'DELETE') {
      mine = [];
      return _json({'deleted': true});
    }
    return _json({'error': 'Not found'}, 404);
  });

  Iterable<http.Request> hits(String method, Pattern p) =>
      requests.where((r) => r.method == method && r.url.path.contains(p));
}

Widget _wrap(_SpotServer server, Widget home) {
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

Future<void> _tap(WidgetTester tester, Key key) async {
  await tester.scrollUntilVisible(
    find.byKey(key),
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.tap(find.byKey(key));
  await _settle(tester);
}

/// Types into a field anywhere in the form, scrolling to it first.
Future<void> _type(WidgetTester tester, Key key, String text) async {
  await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
  await tester.pump();
  await tester.scrollUntilVisible(
    find.byKey(key),
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.enterText(find.byKey(key), text);
  await tester.pump();
}

void main() {
  late _Locator loc;
  setUp(() => SpotLocator.instance = loc = _Locator());

  test('the camera view places spots by compass direction', () {
    expect(turnTo(10, 350), 20);
    expect(turnTo(350, 10), -20);
    expect(markerX(bearing: 0, heading: 0, width: 400), 200);
    expect(markerX(bearing: 15, heading: 0, width: 400), 300);
    expect(markerX(bearing: 180, heading: 0, width: 400), isNull);
    // Phone held upright: the back camera facing north, then east.
    expect(cameraHeading([0, 9.8, 0], [0, -40, -20])!, closeTo(0, 0.5));
    expect(cameraHeading([0, 9.8, 0], [-20, -40, 0])!, closeTo(90, 0.5));
    // Lying flat, the top of the phone pointing north.
    final flat = cameraHeading([0, 0, 9.8], [0, 20, -40])!;
    expect(flat < 0.5 || flat > 359.5, isTrue);
  });

  test('a spot left for you opens from the notification', () {
    final n = FliqNotification.fromJson({
      'id': 'n1',
      'type': 'spot',
      'commentText':
          'left a spot just for you. Look for it in SPOT. [s:SMOMO12]',
      'createdAt': '2026-12-24T10:00:00Z',
      'isRead': false,
      'actor': {'id': 'u2', 'username': 'noah', 'displayName': 'Noah'},
    });
    expect(n.spotCode, 'SMOMO12');
    expect(
      n.sentence,
      contains('left a spot just for you. Look for it in SPOT.'),
    );
    expect(n.sentence, isNot(contains('[s:')));
    final s = Spot.fromJson(_SpotServer().spot());
    expect(s.isOpen, isFalse);
    expect(s.text, isNull);
  });

  testWidgets('without location permission, SPOT explains why it asks', (
    tester,
  ) async {
    loc.problem = const SpotLocationException(SpotLocationProblem.denied);
    await tester.pumpWidget(_wrap(_SpotServer(), const SpotScreen()));
    await _settle(tester);
    expect(find.byKey(const Key('spot_location_problem')), findsOneWidget);
    expect(find.textContaining('only while SPOT is open'), findsOneWidget);
    loc.problem = null;
    await tester.tap(find.byKey(const Key('spot_allow_location')));
    await _settle(tester);
    expect(find.byKey(const Key('spot_SMOMO12')), findsOneWidget);
  });

  testWidgets('in approximate mode you browse, but can\'t leave a spot', (
    tester,
  ) async {
    final s = _SpotServer()..approximate = true;
    await tester.pumpWidget(_wrap(s, const SpotScreen()));
    await _settle(tester);
    expect(find.textContaining('Approximate location is on'), findsOneWidget);
    await tester.tap(find.byKey(const Key('spot_leave')));
    await _settle(tester);
    expect(
      find.textContaining('Turn off approximate location first'),
      findsOneWidget,
    );
    expect(find.text('Leave a spot'), findsOneWidget); // still on the list
    await tester.tap(find.byKey(const Key('spot_precise_switch')));
    await _settle(tester);
    expect(s.hits('PATCH', '/spot/settings'), isNotEmpty);
    expect(find.textContaining('Using your exact location'), findsOneWidget);
  });

  testWidgets('a nearby spot is locked until you open it there', (
    tester,
  ) async {
    final s = _SpotServer();
    await tester.pumpWidget(_wrap(s, const SpotScreen()));
    await _settle(tester);
    expect(find.text('A message from @noah'), findsOneWidget);
    expect(find.textContaining('under 100 m · N'), findsOneWidget);
    expect(find.textContaining("You're here. Tap to open"), findsOneWidget);
    await tester.tap(find.byKey(const Key('spot_SMOMO12')));
    await _settle(tester);
    expect(find.text('A message is waiting here'), findsOneWidget);
    expect(find.textContaining('Best momos'), findsNothing);
    await _tap(tester, const Key('spot_open'));
    final open = s.hits('POST', '/spot/SMOMO12/open').single;
    expect(jsonDecode(open.body), {
      'lat': 27.4728,
      'lng': 89.639,
      'accuracyM': 8,
    });
    expect(find.textContaining('Best momos'), findsOneWidget);
  });

  testWidgets('a phone sharing only a rough location can\'t open spots', (
    tester,
  ) async {
    final s = _SpotServer();
    loc.fix = const SpotFix(
      lat: 27.47,
      lng: 89.64,
      accuracyM: 2000,
      precise: false,
    );
    await tester.pumpWidget(_wrap(s, const SpotScreen()));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('spot_SMOMO12')));
    await _settle(tester);
    await _tap(tester, const Key('spot_open'));
    expect(s.hits('POST', '/open'), isEmpty);
    expect(find.textContaining('Allow precise location'), findsOneWidget);
  });

  testWidgets(
    'leaving a message spot sends where you stand and who can find it',
    (tester) async {
      final s = _SpotServer();
      await tester.pumpWidget(_wrap(s, const SpotScreen()));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('spot_leave')));
      await _settle(tester);
      expect(
        find.textContaining("Don't leave spots at your home"),
        findsOneWidget,
      );
      await _tap(tester, const Key('spot_submit'));
      expect(find.text('Write a message to leave here.'), findsOneWidget);
      await _type(tester, const Key('spot_text'), 'Great view at sunset');
      await _tap(tester, const Key('spot_vis_followers'));
      await _tap(tester, const Key('spot_radius_100'));
      await _tap(tester, const Key('spot_dur_7d'));
      await _tap(tester, const Key('spot_submit'));
      final b = jsonDecode(s.hits('POST', '/api/spot').single.body) as Map;
      expect(b['kind'], 'message');
      expect(b['text'], 'Great view at sunset');
      expect(b['lat'], 27.4728);
      expect(b['accuracyM'], 8);
      expect(b['visibility'], 'followers');
      expect(b['radiusM'], 100);
      expect(b['duration'], '7d');
      expect(
        find.textContaining('Others will see it in about'),
        findsOneWidget,
      );
    },
  );

  testWidgets('a spot just for someone needs a mutual follow', (tester) async {
    final s = _SpotServer();
    await tester.pumpWidget(_wrap(s, const SpotScreen()));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('spot_leave')));
    await _settle(tester);
    await _type(tester, const Key('spot_text'), 'Happy birthday!');
    await _tap(tester, const Key('spot_vis_people'));
    await _tap(tester, const Key('spot_submit'));
    expect(
      find.text('Add the username of who this spot is for.'),
      findsOneWidget,
    );
    await _type(tester, const Key('spot_people'), '@ava');
    await _tap(tester, const Key('spot_submit'));
    expect(find.textContaining("@ava doesn't"), findsOneWidget);
  });

  testWidgets('your own spots show how many found them, and can be deleted', (
    tester,
  ) async {
    final s = _SpotServer();
    s.mine = [s.spot(code: 'SMINE12', mineToo: true)];
    await tester.pumpWidget(_wrap(s, const SpotScreen()));
    await _settle(tester);
    await tester.tap(find.text('My spots'));
    await _settle(tester);
    expect(find.textContaining('4 found it'), findsOneWidget);
    await tester.tap(find.byKey(const Key('spot_SMINE12')));
    await _settle(tester);
    expect(find.text('4 people found it'), findsOneWidget);
    expect(find.byKey(const Key('spot_report')), findsNothing);
    await tester.tap(find.byKey(const Key('spot_delete')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('spot_delete_yes')));
    await _settle(tester);
    expect(s.hits('DELETE', '/spot/SMINE12'), hasLength(1));
  });

  testWidgets('someone else\'s spot can be reported for stalking', (
    tester,
  ) async {
    final s = _SpotServer();
    await tester.pumpWidget(_wrap(s, const SpotScreen()));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('spot_SMOMO12')));
    await _settle(tester);
    expect(find.byKey(const Key('spot_delete')), findsNothing);
    await tester.tap(find.byKey(const Key('spot_report')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('spot_report_stalking')));
    await _settle(tester);
    expect(jsonDecode(s.hits('POST', '/report').single.body), {
      'reason': 'stalking',
    });
    expect(
      find.textContaining('contact local emergency services'),
      findsOneWidget,
    );
  });

  testWidgets('the camera view shows spots ahead and counts ones behind', (
    tester,
  ) async {
    final server = _SpotServer();
    final ahead = Spot.fromJson(server.spot());
    final behind = Spot.fromJson({
      ...server.spot(code: 'SBACK12'),
      'bearing': 200,
    });
    Spot? opened;
    await tester.pumpWidget(
      _wrap(
        server,
        SpotArScreen(
          spots: [ahead, behind],
          useCamera: false,
          onOpen: (s) async => opened = s,
        ),
      ),
    );
    await _settle(tester, 2);
    expect(find.textContaining('Finding your direction'), findsOneWidget);
    loc.headings.add(0);
    await _settle(tester, 2);
    expect(find.text('Facing N'), findsOneWidget);
    expect(find.byKey(const Key('spot_ar_SMOMO12')), findsOneWidget);
    expect(find.byKey(const Key('spot_ar_SBACK12')), findsNothing);
    expect(find.text('1'), findsOneWidget);
    await tester.tap(find.byKey(const Key('spot_ar_SMOMO12')));
    expect(opened?.code, 'SMOMO12');
    loc.headings.add(200);
    await _settle(tester, 2);
    expect(find.byKey(const Key('spot_ar_SBACK12')), findsOneWidget);
  });
}
