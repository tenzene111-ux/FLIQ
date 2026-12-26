import 'dart:convert';

import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/auth/fliq_user.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/links/deep_links.dart';
import 'package:fliq_mobile/core/models/inbox.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/portals/journey_editor_screen.dart';
import 'package:fliq_mobile/features/portals/journey_screen.dart';
import 'package:fliq_mobile/features/portals/my_portals_screen.dart';
import 'package:fliq_mobile/features/portals/portal_history_screen.dart';
import 'package:fliq_mobile/features/portals/portal_screen.dart';
import 'package:fliq_mobile/features/portals/video_portals.dart';
import 'package:fliq_mobile/core/models/portal.dart';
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

Map<String, dynamic> _card(
  String code, {
  String kind = 'profile',
  String title = 'Meet Bob',
  bool ok = true,
  String action = 'open',
  String? reason,
  String? need,
  Map<String, dynamic>? open,
  Map<String, dynamic>? fallback,
}) => {
  'code': code,
  'kind': kind,
  'title': title,
  'note': 'Start here',
  'owner': userJson(id: 'id-bob', username: 'bob'),
  'url': 'https://fliqapp.app/p/$code',
  'can': {
    'ok': ok,
    'action': ok ? action : null,
    'reason': reason,
    'need': need,
  },
  'target': ok
      ? {
          'kind': kind,
          'id': 'id-bob',
          'title': title,
          'subtitle': '@bob · 10 followers',
          'imageUrl': null,
          'startsAt': action == 'wait' ? '2026-12-25T14:00:00Z' : null,
          'open': open ?? {'username': 'bob'},
        }
      : null,
  'fallback': fallback,
};

/// FLIQ PORTALS routes in front of the usual fake server.
class _PortalServer {
  _PortalServer();
  final base = FakeFliqServer();
  final requests = <http.Request>[];
  final cards = <String, Map<String, dynamic>>{};
  final journey = <String, dynamic>{};
  Map<String, dynamic>? journeyPlace;
  String openAction = 'open';
  final mine = <Map<String, dynamic>>[];
  final history = <Map<String, dynamic>>[];
  final onVideo = <Map<String, dynamic>>[];

  http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  late final client = MockClient((r) async {
    final path = r.url.path.replaceFirst('/api', '');
    if (!path.startsWith('/portals') && !path.startsWith('/realm')) {
      final copy = http.Request(r.method, r.url)
        ..headers.addAll(r.headers)
        ..bodyBytes = r.bodyBytes;
      return http.Response.fromStream(await base.client.send(copy));
    }
    requests.add(r);
    final body = r.body.isEmpty
        ? <String, dynamic>{}
        : (jsonDecode(r.body) as Map).cast<String, dynamic>();
    final p = RegExp(r'^/portals/p/(\w+)$').firstMatch(path);
    if (p != null) {
      final c = cards[p.group(1)];
      if (c == null)
        return _json({
          'error': "This portal doesn't exist or isn't shared with you.",
        }, 404);
      return _json({'portal': c, 'journey': journeyPlace, 'mine': false});
    }
    final o = RegExp(r'^/portals/p/(\w+)/open$').firstMatch(path);
    if (o != null) {
      final c = cards[o.group(1)]!;
      final join = body['join'] == true;
      return _json({
        'action': join ? 'open' : (c['can'] as Map)['action'] ?? openAction,
        'target': c['target'],
        'journey': journeyPlace == null
            ? null
            : {...journeyPlace!, 'step': journeyPlace!['step']},
      });
    }
    if (path.startsWith('/portals/j/'))
      return _json({'journey': journey, 'mine': false});
    if (path == '/portals' && r.method == 'GET') {
      return _json({
        'kinds': ['video', 'profile'],
        'coming': [],
        'portals': mine,
        'journeys': [],
      });
    }
    if (path == '/portals' && r.method == 'POST') {
      final made = {
        'id': 'np',
        'code': 'NEWCODE1',
        'kind': body['kind'],
        'targetId': body['targetId'],
        'title': body['title'] ?? 'x',
        'access': body['access'],
        'invited': body['invited'] ?? [],
        'link': 'https://fliqapp.app/p/NEWCODE1',
        'enabled': true,
        'opens': 0,
      };
      return _json({'portal': made}, 201);
    }
    if (RegExp(r'^/portals/\w+$').hasMatch(path) && r.method == 'PATCH') {
      final m = mine.firstWhere((x) => path.endsWith(x['id'] as String));
      m.addAll(body);
      return _json({'portal': m});
    }
    if (path == '/portals/journeys' && r.method == 'POST') {
      return _json({
        'journey': {
          'id': 'j1',
          'code': 'JRN00001',
          'title': body['title'],
          'access': body['access'],
          'link': 'https://fliqapp.app/j/JRN00001',
          'enabled': true,
          'steps': body['steps'],
        },
      }, 201);
    }
    if (path == '/portals/history' && r.method == 'GET')
      return _json({'history': history});
    if (path == '/portals/history' && r.method == 'DELETE') {
      history.clear();
      return _json({'deleted': 1});
    }
    if (path == '/realm/mine') {
      return _json({
        'realms': [
          {
            'code': 'wld12345',
            'title': 'Lantern Island',
            'status': 'published',
            'role': 'owner',
            'owner': {'id': 'u1', 'username': 'alice', 'displayName': 'Alice'},
          },
          {
            'code': 'draft111',
            'title': 'Not ready',
            'status': 'draft',
            'role': 'owner',
            'owner': {'id': 'u1', 'username': 'alice', 'displayName': 'Alice'},
          },
        ],
      });
    }
    if (path.startsWith('/portals/on/video/'))
      return _json({'portals': onVideo});
    if (path.startsWith('/portals/on/user/'))
      return _json({'portals': [], 'journeys': []});
    return _json({'error': 'Not found'}, 404);
  });

  Iterable<http.Request> hits(String method, Pattern p) =>
      requests.where((r) => r.method == method && r.url.path.contains(p));
}

Widget _wrap(_PortalServer server, Widget home) {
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

Map<String, dynamic> _mine(
  String id, {
  String access = 'everyone',
  bool enabled = true,
}) => {
  'id': id,
  'code': 'CODE$id',
  'kind': 'video',
  'targetId': 'v1',
  'title': 'Portal $id',
  'access': access,
  'invited': [],
  'link': 'https://fliqapp.app/p/CODE$id',
  'enabled': enabled,
  'opens': 4,
  'onProfile': true,
  'target': {
    'kind': 'video',
    'id': 'v1',
    'title': 'Portal $id',
    'subtitle': 'Video by @alice',
    'open': {'videoId': 'v1'},
  },
};

void main() {
  group('links', () {
    test('portal and journey links are read, with key and journey', () {
      final p = parseFliqLink(
        Uri.parse('https://fliqapp.app/p/ab12cd34?k=sekret&j=JRN00001'),
      );
      expect(p, isA<PortalLink>());
      p as PortalLink;
      expect(p.code, 'AB12CD34');
      expect(p.key, 'sekret');
      expect(p.journey, 'JRN00001');
      final j = parseFliqLink(Uri.parse('https://www.fliqapp.app/j/JRN00001'));
      expect(j, isA<JourneyLink>());
      expect(
        parseFliqLink(Uri.parse('https://evil.example/p/AB12CD34')),
        isNull,
      );
    });

    test(
      'a portal invite notification opens the portal and hides the code',
      () {
        final n = FliqNotification.fromJson({
          'id': 'n1',
          'type': 'portal',
          'actor': userJson(id: 'id-bob', username: 'bob'),
          'commentText':
              'shared a private portal with you: Backstage [p:AB12CD34]',
          'isRead': false,
          'createdAt': '2026-12-21T10:00:00Z',
        });
        expect(n.portalLink?.path, 'p');
        expect(n.portalLink?.code, 'AB12CD34');
        expect(n.sentence, 'Bob shared a private portal with you: Backstage');
      },
    );
  });

  testWidgets(
    'a portal link shows the card, then goes through with the portal bar',
    (tester) async {
      final s = _PortalServer()..cards['AB12CD34'] = _card('AB12CD34');
      await tester.pumpWidget(_wrap(s, const PortalScreen(code: 'AB12CD34')));
      await _settle(tester);
      expect(find.text('Meet Bob'), findsWidgets);
      expect(find.text('Start here'), findsOneWidget);
      await tester.tap(find.byKey(const Key('portal_go')));
      await _settle(tester, 20);
      final open = s.hits('POST', '/portals/p/AB12CD34/open').single;
      expect((jsonDecode(open.body) as Map)['from'], {
        'kind': 'link',
        'id': 'AB12CD34',
      });
      expect(find.byKey(const Key('portal_bar')), findsOneWidget);
      expect(find.text('Opened through a portal'), findsOneWidget);
      await tester.tap(find.byKey(const Key('portal_back')));
      await _settle(tester);
      expect(find.byKey(const Key('portal_bar')), findsNothing);
    },
  );

  testWidgets('followers-only: says why and offers to follow', (tester) async {
    final s = _PortalServer()
      ..cards['LOCKED01'] = _card(
        'LOCKED01',
        ok: false,
        reason: 'Only followers can open this portal. Follow to open it.',
        need: 'follow',
      );
    await tester.pumpWidget(_wrap(s, const PortalScreen(code: 'LOCKED01')));
    await _settle(tester);
    expect(
      find.text('Only followers can open this portal. Follow to open it.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('portal_go')), findsNothing);
    await tester.tap(find.byKey(const Key('portal_follow')));
    await _settle(tester);
    expect(
      s.base.requests.where(
        (r) => r.method == 'POST' && r.url.path.endsWith('/users/bob/follow'),
      ),
      isNotEmpty,
    );
  });

  testWidgets('an ended LIVE offers the host\'s profile instead', (
    tester,
  ) async {
    final s = _PortalServer()
      ..cards['ENDED001'] = _card(
        'ENDED001',
        kind: 'live',
        ok: false,
        reason: 'This LIVE has ended.',
        fallback: {
          'kind': 'profile',
          'id': 'id-bob',
          'username': 'bob',
          'title': 'Bob',
        },
      );
    await tester.pumpWidget(_wrap(s, const PortalScreen(code: 'ENDED001')));
    await _settle(tester);
    expect(find.text('This LIVE has ended.'), findsOneWidget);
    expect(find.text('See Bob'), findsOneWidget);
  });

  testWidgets('a group-chat portal asks before joining', (tester) async {
    final s = _PortalServer()
      ..cards['GROUP001'] = _card(
        'GROUP001',
        kind: 'chat',
        title: 'Film club',
        action: 'join',
        open: {'conversationId': 'conv1', 'name': 'Film club', 'isGroup': true},
      );
    await tester.pumpWidget(_wrap(s, const PortalScreen(code: 'GROUP001')));
    await _settle(tester);
    expect(find.text('Join and open'), findsOneWidget);
    await tester.tap(find.byKey(const Key('portal_go')));
    await _settle(tester);
    expect(find.text('Join Film club?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('portal_join')));
    await _settle(tester, 20);
    final opens = s.hits('POST', '/portals/p/GROUP001/open').toList();
    expect(opens, hasLength(2));
    expect((jsonDecode(opens.last.body) as Map)['join'], true);
    expect(find.byKey(const Key('portal_bar')), findsOneWidget);
  });

  testWidgets('an event that hasn\'t started says when', (tester) async {
    final s = _PortalServer()
      ..cards['EVENT001'] = _card(
        'EVENT001',
        kind: 'event',
        title: 'Album night',
        action: 'wait',
      );
    await tester.pumpWidget(_wrap(s, const PortalScreen(code: 'EVENT001')));
    await _settle(tester);
    expect(find.textContaining('Starts 25 Dec'), findsOneWidget);
    expect(find.text('Not started yet'), findsOneWidget);
  });

  testWidgets(
    'a journey shows its steps, carries on, and the bar knows the step and next',
    (tester) async {
      final s = _PortalServer()
        ..cards['STEP0001'] = _card('STEP0001', title: 'First stop')
        ..cards['STEP0002'] = _card('STEP0002', title: 'Second stop')
        ..journey.addAll({
          'code': 'JRN00001',
          'title': 'Start with me',
          'description': 'Two stops',
          'url': 'https://fliqapp.app/j/JRN00001',
          'owner': userJson(id: 'id-bob', username: 'bob'),
          'steps': [
            {
              'position': 0,
              'label': 'Watch first',
              'portal': _card('STEP0001', title: 'First stop'),
            },
            {
              'position': 1,
              'label': null,
              'portal': _card('STEP0002', title: 'Second stop'),
            },
          ],
          'progress': null,
        })
        ..journeyPlace = {
          'code': 'JRN00001',
          'title': 'Start with me',
          'step': 0,
          'total': 2,
          'prev': null,
          'next': {'code': 'STEP0002', 'title': 'Second stop'},
        };
      await tester.pumpWidget(_wrap(s, const JourneyScreen(code: 'JRN00001')));
      await _settle(tester);
      expect(find.text('Start with me'), findsOneWidget);
      expect(find.textContaining('2 steps'), findsOneWidget);
      expect(find.byKey(const Key('portal_card_STEP0001')), findsOneWidget);
      await tester.tap(find.byKey(const Key('journey_start')));
      await _settle(tester, 20);
      final open = s.hits('POST', '/portals/p/STEP0001/open').single;
      expect((jsonDecode(open.body) as Map)['j'], 'JRN00001');
      expect(find.text('Step 1 of 2 · Start with me'), findsOneWidget);
      s.journeyPlace = {
        ...s.journeyPlace!,
        'step': 1,
        'next': null,
        'prev': {'code': 'STEP0001', 'title': 'First stop'},
      };
      await tester.tap(find.byKey(const Key('portal_next')));
      await _settle(tester, 20);
      expect(s.hits('POST', '/portals/p/STEP0002/open'), hasLength(1));
      expect(find.text('Step 2 of 2 · Start with me'), findsOneWidget);
    },
  );

  testWidgets('my portals: list with who can open and opens, switch one off', (
    tester,
  ) async {
    final s = _PortalServer()
      ..mine.addAll([_mine('a'), _mine('b', access: 'invited')]);
    await tester.pumpWidget(_wrap(s, const MyPortalsScreen()));
    await _settle(tester);
    expect(find.text('Portal a'), findsOneWidget);
    expect(
      find.textContaining('Everyone · 4 opens · on your profile'),
      findsOneWidget,
    );
    expect(find.textContaining('Only people I invite'), findsOneWidget);
    await tester.tap(find.byKey(const Key('portal_card_CODEa')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('portal_menu_toggle')));
    await _settle(tester);
    final patch = s.hits('PATCH', '/portals/a').single;
    expect(jsonDecode(patch.body), {'enabled': false});
    expect(find.textContaining('switched off'), findsOneWidget);
  });

  testWidgets('making a portal from a video: private, invited, on my profile', (
    tester,
  ) async {
    final s = _PortalServer();
    await tester.pumpWidget(
      _wrap(
        s,
        const NewPortalScreen(
          kind: 'video',
          targetId: 'v1',
          targetTitle: 'My clip',
        ),
      ),
    );
    await _settle(tester);
    expect(find.text('My clip'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('portal_note')),
      'Before the LIVE',
    );
    await tester.tap(find.byKey(const Key('access_invited')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('portal_invited')),
      '@maya, noah',
    );
    await tester.drag(find.byType(ListView).first, const Offset(0, -500));
    await tester.pump();
    await tester.tap(find.byKey(const Key('portal_on_profile')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('portal_save')));
    await _settle(tester);
    final body = jsonDecode(s.hits('POST', '/portals').single.body) as Map;
    expect(body['kind'], 'video');
    expect(body['targetId'], 'v1');
    expect(body['title'], 'My clip');
    expect(body['note'], 'Before the LIVE');
    expect(body['access'], 'invited');
    expect(body['invited'], ['maya', 'noah']);
    expect(body['onProfile'], true);
  });

  testWidgets('portals can lead to your published FLIQ REALM worlds', (
    tester,
  ) async {
    final s = _PortalServer();
    await tester.pumpWidget(_wrap(s, const NewPortalScreen()));
    await _settle(tester);
    await tester.dragUntilVisible(
      find.byKey(const Key('kind_world')),
      find.byType(GridView),
      const Offset(0, -200),
    );
    await tester.pump();
    expect(find.text('Arrives with FLIQ REALM'), findsNothing);
    await tester.tap(find.byKey(const Key('kind_world')));
    await _settle(tester);
    expect(find.text('Where does it lead?'), findsOneWidget);
    expect(find.byKey(const Key('pick_wld12345')), findsOneWidget);
    expect(find.byKey(const Key('pick_draft111')), findsNothing);
  });

  testWidgets('building a journey keeps the steps in order', (tester) async {
    final s = _PortalServer();
    final portals = [
      MyPortal.fromJson(_mine('a')),
      MyPortal.fromJson(_mine('b')),
    ];
    await tester.pumpWidget(_wrap(s, JourneyEditorScreen(portals: portals)));
    await _settle(tester);
    await tester.enterText(
      find.byKey(const Key('journey_title')),
      'Start with me',
    );
    for (final code in ['CODEb', 'CODEa']) {
      await tester.tap(find.byKey(const Key('journey_add_step')));
      await _settle(tester);
      await tester.tap(find.byKey(Key('add_step_$code')));
      await _settle(tester);
    }
    expect(find.text('Steps (2)'), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, -800));
    await tester.pump();
    await tester.tap(find.byKey(const Key('journey_save')));
    await _settle(tester);
    final body =
        jsonDecode(s.hits('POST', '/portals/journeys').single.body) as Map;
    expect(body['title'], 'Start with me');
    expect(
      [for (final x in body['steps'] as List) (x as Map)['portalId']],
      ['b', 'a'],
    );
  });

  testWidgets('history lists where I went and can be cleared', (tester) async {
    final s = _PortalServer()
      ..history.add({
        'at': '2026-12-21T09:00:00Z',
        'portal': _card('HIST0001', title: 'Old stop'),
      });
    await tester.pumpWidget(_wrap(s, const PortalHistoryScreen()));
    await _settle(tester);
    expect(find.text('Old stop'), findsOneWidget);
    await tester.tap(find.byKey(const Key('history_clear')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('history_clear_yes')));
    await _settle(tester);
    expect(s.hits('DELETE', '/portals/history'), hasLength(1));
    expect(find.text('No portals yet'), findsOneWidget);
  });

  testWidgets(
    'cards on a video load only once it has been on screen a moment',
    (tester) async {
      final s = _PortalServer()
        ..onVideo.add(_card('ONVID001', title: 'Next: my LIVE'));
      await tester.pumpWidget(
        _wrap(
          s,
          const Scaffold(body: VideoPortals(videoId: 'vx1', active: false)),
        ),
      );
      await _settle(tester, 20);
      expect(s.hits('GET', '/portals/on/video/vx1'), isEmpty);
      await tester.pumpWidget(
        _wrap(
          s,
          const Scaffold(body: VideoPortals(videoId: 'vx1', active: true)),
        ),
      );
      await _settle(tester, 5);
      expect(s.hits('GET', '/portals/on/video/vx1'), isEmpty);
      await _settle(tester, 10);
      expect(s.hits('GET', '/portals/on/video/vx1'), hasLength(1));
      expect(find.text('Next: my LIVE'), findsOneWidget);
    },
  );
}
