import 'dart:convert';

import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/data/proof_api.dart';
import 'package:fliq_mobile/core/models/proof.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/proof/profile_proof.dart';
import 'package:fliq_mobile/features/proof/proof_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/in_memory_token_storage.dart';

Map<String, dynamic> _u(String name) =>
    userJson(id: 'id-$name', username: name);

Map<String, dynamic> _cred(
  String id, {
  String kind = 'skill',
  String title = 'Video editing',
  String status = 'active',
  String visibility = 'public',
  String issuer = 'peer',
  List<String> vouchers = const ['noah', 'ava'],
  List<Map<String, dynamic>> asked = const [],
}) => {
  'id': id,
  'kind': kind,
  'title': title,
  'detail': kind == 'skill' ? 'Cuts and colour' : null,
  'claims': kind == 'project' ? {'videoId': 'v1', 'role': 'camera'} : {},
  'issuer': issuer,
  'code': 'ABCD${id.toUpperCase()}',
  'status': status,
  'statusText': status == 'active' ? 'Verified' : 'Waiting for vouches',
  'issuedAt': status == 'active' ? '2026-12-18T10:00:00Z' : null,
  'expiresAt': status == 'active' ? '2029-12-18T10:00:00Z' : null,
  'vouchedBy': [
    for (final v in vouchers)
      {'user': _u(v), 'relation': 'cocreate', 'note': null},
  ],
  'visibility': visibility,
  'revokedReason': null,
  'vouchesNeeded': kind == 'skill' ? 2 : 0,
  'asked': asked,
  'createdAt': '2026-12-18T09:00:00Z',
};

/// A FLIQ server for PROOF: the signed-in person has a verified skill, a
/// skill waiting for vouches, a project credential and an achievement.
class _ProofServer {
  final requests = <http.Request>[];
  bool askedOfMe = true;
  bool collaborators = true;

  Map<String, dynamic> overview() => {
    'credentials': [
      _cred('s1'),
      _cred(
        's2',
        title: 'Colour grading',
        status: 'pending',
        vouchers: const ['noah'],
        asked: [
          {'user': _u('noah'), 'status': 'vouched'},
          {'user': _u('ava'), 'status': 'waiting'},
        ],
      ),
      _cred(
        'p1',
        kind: 'project',
        title: 'Camera on "Beach film"',
        issuer: 'system',
        visibility: 'private',
        vouchers: const [],
      ),
      _cred(
        'a1',
        kind: 'achievement',
        title: 'First video',
        issuer: 'system',
        visibility: 'private',
        vouchers: const [],
      ),
    ],
    'collaborators': collaborators
        ? [
            {
              'user': _u('noah'),
              'relations': ['cocreate'],
              'projects': 2,
              'credits': 0,
              'lastAt': '2026-12-18T10:00:00Z',
            },
            {
              'user': _u('ava'),
              'relations': ['credit'],
              'projects': 0,
              'credits': 1,
              'lastAt': '2026-12-17T10:00:00Z',
            },
          ]
        : [],
    'settings': {'showOnProfile': true, 'collabVisibility': 'private'},
    'shares': [
      {
        'id': 'sh1',
        'token': 'tok123',
        'label': 'For the studio',
        'credentialIds': ['s1'],
        'includeCollabs': true,
        'expiresAt': '2027-01-18T10:00:00Z',
        'expired': false,
        'views': 4,
        'createdAt': '2026-12-18T10:00:00Z',
      },
    ],
    'askedOfMe': askedOfMe
        ? [
            {
              'credentialId': 'x9',
              'title': 'Sound design',
              'detail': null,
              'claims': {},
              'holder': _u('liam'),
              'askedAt': '2026-12-18T10:00:00Z',
            },
          ]
        : [],
    'rules': {'vouchesNeeded': 2, 'maxAsks': 5, 'minVoucherAgeDays': 7},
  };

  http.Client get client => MockClient((req) async {
    requests.add(req);
    final p = req.url.path.replaceFirst('/api', '');
    Map<String, dynamic> body = {};
    var status = 200;
    if (req.method == 'GET' && p == '/proof/me') {
      body = overview();
    } else if (req.method == 'GET' && p.startsWith('/proof/users/')) {
      body = {
        'user': _u('noah'),
        'credentials': [_cred('s1')],
        'collaborators': null,
      };
    } else if (req.method == 'POST' && p == '/proof/skills') {
      status = 201;
      body = {'credential': _cred('s3', status: 'pending', vouchers: const [])};
    } else if (req.method == 'POST' && p.endsWith('/vouch')) {
      body = {'vouched': true, 'status': 'active'};
    } else if (req.method == 'POST' && p.endsWith('/decline')) {
      body = {'declined': true};
    } else if (req.method == 'POST' && p.endsWith('/report')) {
      status = 201;
      body = {'reported': true};
    } else if (req.method == 'PATCH' && p.startsWith('/proof/credentials/')) {
      body = {'id': p.split('/').last, ...jsonDecode(req.body) as Map};
    } else if (req.method == 'DELETE' && p.startsWith('/proof/credentials/')) {
      body = {'deleted': true};
    } else if (req.method == 'POST' && p == '/proof/shares') {
      status = 201;
      body = {
        'share': {
          'id': 'sh2',
          'token': 'tok456',
          'label': null,
          'credentialIds': (jsonDecode(req.body) as Map)['credentialIds'],
          'includeCollabs': false,
          'expiresAt': null,
          'expired': false,
          'views': 0,
          'createdAt': '2026-12-19T10:00:00Z',
        },
      };
    } else if (req.method == 'DELETE' && p.startsWith('/proof/shares/')) {
      body = {'stopped': true};
    } else if (req.method == 'PATCH' && p == '/proof/settings') {
      body = {
        'settings': {
          'showOnProfile': true,
          'collabVisibility': 'private',
          ...jsonDecode(req.body) as Map,
        },
      };
    } else {
      status = 404;
      body = {'error': 'Not found'};
    }
    return http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );
  });

  http.Request? last(String method, String path) =>
      requests
              .lastWhere(
                (r) => r.method == method && r.url.path == '/api$path',
                orElse: () => http.Request('NONE', Uri()),
              )
              .method ==
          'NONE'
      ? null
      : requests.lastWhere(
          (r) => r.method == method && r.url.path == '/api$path',
        );

  Map<String, dynamic> body(String method, String path) =>
      jsonDecode(last(method, path)!.body) as Map<String, dynamic>;
}

Widget _app(_ProofServer server, Widget home) => Provider<FliqApi>.value(
  value: FliqApi(
    ApiClient(
      baseUrl: 'http://test/api',
      tokenStorage: InMemoryTokenStorage('tok-1'),
      client: server.client,
    ),
  ),
  child: MaterialApp(home: home),
);

Future<void> _settle(WidgetTester tester, [int steps = 8]) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.tap(f);
  await _settle(tester);
}

void main() {
  setUp(() {
    // Share links and check links open the phone's share sheet; tests skip it.
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  test('credentials read the server shape, with no score', () {
    final o = ProofOverview.fromJson(_ProofServer().overview());
    expect(o.credentials, hasLength(4));
    expect(o.credentials.first.isActive, isTrue);
    expect(o.credentials.first.vouchedBy.map((v) => v.user.username), [
      'noah',
      'ava',
    ]);
    expect(o.credentials[1].asked.last.status, 'waiting');
    expect(o.credentials[2].videoId, 'v1');
    expect(o.collaborators.first.summary, '2 shared projects');
    expect(o.collaborators.last.summary, '1 credit');
    expect(o.shares.single.views, 4);
    expect(o.askedOfMe.single.holder.username, 'liam');
    expect(proofCheckUrl('ABCD'), endsWith('/proof/v/ABCD'));
  });

  testWidgets('my credentials are grouped, with status and who sees them', (
    tester,
  ) async {
    final server = _ProofServer();
    await tester.pumpWidget(_app(server, const ProofScreen()));
    await _settle(tester);
    expect(find.text('SKILLS'), findsOneWidget);
    expect(find.text('PROJECTS'), findsOneWidget);
    expect(find.text('ACHIEVEMENTS'), findsOneWidget);
    expect(find.text('✓ Verified'), findsWidgets);
    expect(find.text('1/2 vouches'), findsOneWidget);
    expect(find.text('Requests · 1'), findsOneWidget);
    expect(find.textContaining('no scores'), findsOneWidget);
    expect(find.textContaining('Only me'), findsWidgets);
  });

  testWidgets('a credential can be made public and its check link copied', (
    tester,
  ) async {
    final server = _ProofServer();
    await tester.pumpWidget(_app(server, const ProofScreen()));
    await _settle(tester);
    // Scroll the last card clear of the "Add a skill" button first.
    await tester.drag(find.byType(ListView).first, const Offset(0, -600));
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('credential_a1')));
    expect(find.text('Check code: ABCDA1'), findsOneWidget);
    await _tap(tester, find.text('Everyone'));
    expect(server.body('PATCH', '/proof/credentials/a1'), {
      'visibility': 'public',
    });
    // FLIQ-given credentials can't be removed, only hidden.
    expect(find.byKey(const Key('credential_delete')), findsNothing);
  });

  testWidgets('a waiting skill shows who has not vouched yet, and can go', (
    tester,
  ) async {
    final server = _ProofServer();
    await tester.pumpWidget(_app(server, const ProofScreen()));
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('credential_s2')));
    expect(find.text('Waiting for @ava'), findsOneWidget);
    expect(find.byKey(const Key('credential_copy')), findsNothing);
    await _tap(tester, find.byKey(const Key('credential_delete')));
    expect(server.last('DELETE', '/proof/credentials/s2'), isNotNull);
  });

  testWidgets('adding a skill asks only people you worked with', (
    tester,
  ) async {
    final server = _ProofServer();
    await tester.pumpWidget(_app(server, const ProofScreen()));
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('proof_add_skill')));
    final send = find.byKey(const Key('skill_send'));
    expect(tester.widget<FilledButton>(send).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('skill_title')), 'Lighting');
    await _tap(tester, find.byKey(const Key('ask_noah')));
    await _tap(tester, find.byKey(const Key('ask_ava')));
    expect(find.byKey(const Key('ask_liam')), findsNothing);
    await _tap(tester, send);
    expect(server.body('POST', '/proof/skills'), {
      'title': 'Lighting',
      'ask': ['noah', 'ava'],
      'videoIds': [],
    });
    expect(find.text('Asked 2 people to vouch'), findsOneWidget);
  });

  testWidgets('with no collaborators, the skill sheet explains why', (
    tester,
  ) async {
    final server = _ProofServer()..collaborators = false;
    await tester.pumpWidget(_app(server, const ProofScreen()));
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('proof_add_skill')));
    expect(
      find.textContaining('Only people you have worked with'),
      findsOneWidget,
    );
  });

  testWidgets('a request to vouch can be answered', (tester) async {
    final server = _ProofServer();
    await tester.pumpWidget(_app(server, const ProofScreen(initialTab: 1)));
    await _settle(tester);
    expect(find.text('Sound design'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('vouch_x9')));
    await tester.enterText(find.byKey(const Key('vouch_note')), 'Saw it live');
    await _tap(tester, find.byKey(const Key('vouch_confirm')));
    expect(server.body('POST', '/proof/credentials/x9/vouch'), {
      'note': 'Saw it live',
    });
    expect(find.text('Thanks! Their skill is now verified.'), findsOneWidget);
  });

  testWidgets('a request can be declined', (tester) async {
    final server = _ProofServer();
    await tester.pumpWidget(_app(server, const ProofScreen(initialTab: 1)));
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('decline_x9')));
    expect(server.last('POST', '/proof/credentials/x9/decline'), isNotNull);
  });

  testWidgets('worked-with lists collaborators and who can see them', (
    tester,
  ) async {
    final server = _ProofServer();
    await tester.pumpWidget(_app(server, const ProofScreen(initialTab: 2)));
    await _settle(tester);
    expect(find.text('Who can see this: Only me'), findsOneWidget);
    expect(find.textContaining('2 shared projects'), findsOneWidget);
    expect(find.textContaining('1 credit'), findsOneWidget);
  });

  testWidgets('links show views and can be turned off', (tester) async {
    final server = _ProofServer();
    await tester.pumpWidget(_app(server, const ProofScreen(initialTab: 3)));
    await _settle(tester);
    expect(find.text('For the studio'), findsOneWidget);
    expect(find.textContaining('4 views'), findsOneWidget);
    await _tap(tester, find.byType(PopupMenuButton<String>));
    await _tap(tester, find.text('Turn off'));
    expect(server.last('DELETE', '/proof/shares/sh1'), isNotNull);
  });

  testWidgets('a new link shares only picked, verified credentials', (
    tester,
  ) async {
    final server = _ProofServer();
    await tester.pumpWidget(_app(server, const ProofScreen(initialTab: 3)));
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('proof_new_link')));
    // Only verified ones are offered.
    expect(find.byKey(const Key('pick_s2')), findsNothing);
    await _tap(tester, find.byKey(const Key('pick_s1')));
    await _tap(tester, find.text('7 days'));
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('share_make')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await _settle(tester);
    expect(server.body('POST', '/proof/shares'), {
      'credentialIds': ['s1'],
      'includeCollabs': false,
      'expiresInDays': 7,
    });
  });

  testWidgets('privacy settings are saved', (tester) async {
    final server = _ProofServer();
    await tester.pumpWidget(_app(server, const ProofScreen()));
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('proof_privacy')));
    await _tap(tester, find.byKey(const Key('privacy_show')));
    await _tap(tester, find.text('Followers').last);
    await _tap(tester, find.byKey(const Key('privacy_save')));
    expect(server.body('PATCH', '/proof/settings'), {
      'showOnProfile': false,
      'collabVisibility': 'followers',
    });
  });

  testWidgets(
    "someone's profile shows their credentials, which can be reported",
    (tester) async {
      final server = _ProofServer();
      await tester.pumpWidget(
        _app(server, const Scaffold(body: ProfileProofChip(username: 'noah'))),
      );
      await _settle(tester);
      expect(find.text('1 credential'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('profile_proof')));
      expect(find.text("@noah's credentials"), findsOneWidget);
      await _tap(tester, find.byKey(const Key('credential_s1')));
      await _tap(tester, find.byKey(const Key('credential_report')));
      await tester.enterText(
        find.byKey(const Key('report_reason')),
        'They never did this',
      );
      await _tap(tester, find.byKey(const Key('report_send')));
      expect(server.body('POST', '/proof/credentials/s1/report'), {
        'reason': 'They never did this',
      });
    },
  );
}
