import 'dart:convert';

import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/auth/fliq_user.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/models/video.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/dna/dna_inbox_screen.dart';
import 'package:fliq_mobile/features/dna/lineage_screen.dart';
import 'package:fliq_mobile/features/feed/video_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/fake_video_player.dart';
import '../../helpers/in_memory_token_storage.dart';

Map<String, dynamic> _u(String name) =>
    userJson(id: 'id-$name', username: name);

/// A FLIQ server with one stitch ("v2", by ava) of an original ("v1", by
/// alice), and a duet of the stitch ("v3", by liam).
class _DnaServer {
  final String owner = 'ava';
  final requests = <http.Request>[];
  String policy = 'approval';
  String stitchState = 'ask';
  String noahStatus = 'accepted';
  bool verified = true;
  List<Map<String, dynamic>> claims = [];
  List<Map<String, dynamic>> incoming = [];

  Map<String, dynamic> node(
    String id,
    String user,
    String kind,
    int depth, {
    String? parent,
    bool current = false,
  }) => {
    'id': id,
    'parentId': parent,
    'kind': kind,
    'depth': depth,
    'isCurrent': current,
    'hidden': false,
    'removed': false,
    'user': _u(user),
    'caption': 'Clip $id',
    'thumbnailUrl': null,
    'createdAt': '2026-12-18T10:00:00Z',
  };

  Map<String, dynamic> dna(String me) {
    final isOwner = me == owner;
    final tree = [
      node('v1', 'alice', 'original', 0),
      node('v2', owner, 'stitch', 1, parent: 'v1', current: true),
      node('v3', 'liam', 'duet', 2, parent: 'v2'),
    ];
    return {
      'video': {
        'id': 'v2',
        'caption': 'My stitch',
        'thumbnailUrl': null,
        'status': 'published',
        'createdAt': '2026-12-18T10:00:00Z',
        'user': _u(owner),
      },
      'isOwner': isOwner,
      'origin': {'kind': 'stitch', 'parent': tree[0], 'root': null},
      'sound': null,
      'rights': {
        'remixPolicy': policy,
        'requireCredit': true,
        'remixSharePct': 10,
        'allowDuet': true,
        'allowStitch': true,
        'allowSoundReuse': true,
        'allowDownload': true,
        'allowReuse': true,
      },
      'remix': [
        {'kind': 'duet', 'state': isOwner ? 'yes' : 'yes'},
        {'kind': 'stitch', 'state': isOwner ? 'yes' : stitchState},
        {'kind': 'remix', 'state': isOwner ? 'yes' : 'no'},
      ],
      'myRequests': [],
      'incomingRequests': isOwner ? incoming : [],
      'credits': [
        if (noahStatus == 'accepted' || isOwner || me == 'noah')
          {
            'user': _u('noah'),
            'role': 'editor',
            'status': noahStatus,
            'sharePct': isOwner || me == 'noah' ? 30 : null,
          },
      ],
      'split': isOwner
          ? [
              {'user': _u(owner), 'reason': 'owner', 'pct': 50},
              {'user': _u('noah'), 'reason': 'contributor', 'pct': 30},
              {'user': _u('alice'), 'reason': 'original', 'pct': 20},
            ]
          : null,
      'attributions': [
        {
          'id': 'l1',
          'label': 'Beat by a friend',
          'url': 'https://example.com/beat',
          'createdAt': '2026-12-18T10:00:00Z',
        },
      ],
      'claims': claims,
      'tree': {'rootId': 'v1', 'nodes': tree, 'truncated': false},
      'history': [
        {
          'seq': 1,
          'type': 'created',
          'text': 'Posted as a stitch',
          'actor': _u(owner),
          'data': {},
          'hash': 'abcdef1234567890',
          'createdAt': '2026-12-18T10:00:00Z',
        },
        {
          'seq': 2,
          'type': 'credit_answered',
          'text': 'Credit accepted',
          'actor': _u('noah'),
          'data': {},
          'hash': '1234567890abcdef',
          'createdAt': '2026-12-18T10:05:00Z',
        },
      ],
      'verify': {'ok': verified, 'lines': 2, 'brokenAt': verified ? null : 2},
      'link': 'https://fliqapp.app/video/v2',
      'creditText':
          '"My stitch" by @$owner, stitch of @alice on FLIQ: https://fliqapp.app/video/v2',
    };
  }

  late String me;

  late final client = MockClient((r) async {
    requests.add(r);
    http.Response json(Object body, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: {'content-type': 'application/json'},
    );
    final path = r.url.path.replaceFirst('/api', '');
    if (path == '/videos/v2/dna' && r.method == 'GET')
      return json({'dna': dna(me)});
    if (path == '/videos/v1')
      return json({'video': videoJson('v1', author: 'alice')});
    if (path.startsWith('/videos/v2/dna/') || path.startsWith('/dna/')) {
      if (path == '/dna/credits') {
        return json({
          'credits': [
            {
              'role': 'editor',
              'sharePct': 30,
              'status': 'invited',
              'createdAt': '2026-12-18T10:00:00Z',
              'video': {
                'id': 'v2',
                'caption': 'My stitch',
                'thumbnailUrl': null,
                'user': _u(owner),
              },
            },
          ],
        });
      }
      if (path == '/dna/remix-requests' || path == '/dna/claims')
        return json({'requests': [], 'claims': []});
      return json({'ok': true}, r.method == 'POST' ? 201 : 200);
    }
    if (path == '/gifts') {
      return json({
        'gifts': [
          {'id': 'g1', 'name': 'Rose', 'emoji': '🌹', 'coinCost': 10},
        ],
      });
    }
    if (path == '/wallet') return json({'balance': 500, 'diamonds': 0});
    if (path.endsWith('/view')) return json({'ok': true});
    return json({'error': 'not found: ${r.method} $path'}, 404);
  });

  http.Request? last(String method, String path) {
    for (final r in requests.reversed) {
      if (r.method == method && r.url.path == '/api$path') return r;
    }
    return null;
  }

  Map<String, dynamic> body(String method, String path) =>
      jsonDecode(last(method, path)!.body) as Map<String, dynamic>;
}

Widget _app(_DnaServer server, Widget home, {required String me}) {
  server.me = me;
  final api = ApiClient(
    baseUrl: 'http://test/api',
    tokenStorage: InMemoryTokenStorage('tok-1'),
    client: server.client,
  );
  final auth = AuthState(
    repository: AuthRepository(
      apiClient: api,
      tokenStorage: InMemoryTokenStorage('tok-1'),
    ),
  )..user = FliqUser(id: 'id-$me', username: me, displayName: me);
  return MultiProvider(
    providers: [
      Provider<FliqApi>.value(value: FliqApi(api)),
      ChangeNotifierProvider<AuthState>.value(value: auth),
    ],
    child: MaterialApp(home: home),
  );
}

Future<void> _settle(WidgetTester tester, [int steps = 8]) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tapVisible(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await _settle(tester);
}

void main() {
  setUp(FakeVideoPlayer.install);

  testWidgets(
    'a viewer sees the family tree, credits, sources and the locked history',
    (tester) async {
      final server = _DnaServer();
      await tester.pumpWidget(
        _app(server, const LineageScreen(videoId: 'v2'), me: 'bob'),
      );
      await _settle(tester);

      expect(find.byKey(const Key('dna_tree')), findsOneWidget);
      for (final id in ['v1', 'v2', 'v3']) {
        expect(find.byKey(Key('tree_node_$id')), findsOneWidget);
      }
      expect(find.text('@ava · Stitch of @alice'), findsOneWidget);
      expect(
        find.textContaining('History locked and checked (2 records)'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('credit_noah')), findsOneWidget);
      expect(
        find.text('Editor'),
        findsOneWidget,
        reason: "a viewer doesn't see noah's share",
      );
      expect(find.text('Gift shares'), findsNothing);
      expect(find.text('Beat by a friend'), findsOneWidget);
      expect(find.byKey(const Key('dna_rights_save')), findsNothing);
      await tester.ensureVisible(find.byKey(const Key('history_1')));
      expect(find.text('Posted as a stitch'), findsOneWidget);
      expect(find.textContaining('#abcdef12'), findsOneWidget);
    },
  );

  testWidgets('tapping a box in the tree opens that video', (tester) async {
    final server = _DnaServer();
    await tester.pumpWidget(
      _app(server, const LineageScreen(videoId: 'v2'), me: 'bob'),
    );
    await _settle(tester);
    await tester.tap(find.byKey(const Key('tree_node_v1')));
    await _settle(tester);
    expect(server.last('GET', '/videos/v1'), isNotNull);
    expect(find.byType(VideoPage), findsOneWidget);
  });

  testWidgets('a broken history check is shown plainly', (tester) async {
    final server = _DnaServer()..verified = false;
    await tester.pumpWidget(
      _app(server, const LineageScreen(videoId: 'v2'), me: 'bob'),
    );
    await _settle(tester);
    expect(find.textContaining('History check failed'), findsOneWidget);
  });

  testWidgets('a viewer asks the creator before stitching', (tester) async {
    final server = _DnaServer();
    await tester.pumpWidget(
      _app(server, const LineageScreen(videoId: 'v2'), me: 'bob'),
    );
    await _settle(tester);
    expect(find.text('The creator wants to be asked first'), findsOneWidget);
    await _tapVisible(tester, find.byKey(const Key('remix_ask_stitch')));
    await tester.enterText(
      find.byKey(const Key('dna_field_1')),
      'Can I stitch this?',
    );
    await tester.tap(find.byKey(const Key('dna_dialog_ok')));
    await _settle(tester);
    expect(server.body('POST', '/videos/v2/dna/remix-requests'), {
      'kind': 'stitch',
      'note': 'Can I stitch this?',
    });
  });

  testWidgets('the credited person accepts their credit', (tester) async {
    final server = _DnaServer()..noahStatus = 'invited';
    await tester.pumpWidget(
      _app(server, const LineageScreen(videoId: 'v2'), me: 'noah'),
    );
    await _settle(tester);
    expect(
      find.textContaining('30% of gifts · waiting for their OK'),
      findsOneWidget,
    );
    await _tapVisible(tester, find.byKey(const Key('credit_accept')));
    expect(server.body('POST', '/videos/v2/dna/contributors/id-noah/answer'), {
      'accept': true,
    });
  });

  testWidgets('the creator credits someone with a role and a share', (
    tester,
  ) async {
    final server = _DnaServer();
    await tester.pumpWidget(
      _app(server, const LineageScreen(videoId: 'v2'), me: 'ava'),
    );
    await _settle(tester);
    expect(find.text('Gift shares'), findsOneWidget);
    expect(find.byKey(const Key('split_alice')), findsOneWidget);
    expect(
      find.textContaining("20% · Original video's creator"),
      findsOneWidget,
    );

    await _tapVisible(tester, find.byKey(const Key('dna_credit_add')));
    await tester.enterText(find.byKey(const Key('credit_username')), '@maya');
    await tester.tap(find.byKey(const Key('credit_role_music')));
    await tester.pump();
    final slider = tester.widget<Slider>(find.byKey(const Key('credit_share')));
    slider.onChanged!(15);
    await tester.pump();
    await tester.tap(find.byKey(const Key('credit_send')));
    await _settle(tester);
    expect(server.body('POST', '/videos/v2/dna/contributors'), {
      'username': 'maya',
      'role': 'music',
      'sharePct': 15,
    });
  });

  testWidgets('the creator switches remixes to "Ask me" and saves', (
    tester,
  ) async {
    final server = _DnaServer()..policy = 'open';
    await tester.pumpWidget(
      _app(server, const LineageScreen(videoId: 'v2'), me: 'ava'),
    );
    await _settle(tester);
    await _tapVisible(tester, find.byKey(const Key('policy_approval')));
    await _tapVisible(tester, find.byKey(const Key('right_download')));
    await _tapVisible(tester, find.byKey(const Key('dna_rights_save')));
    final body = server.body('PUT', '/videos/v2/dna/rights');
    expect(body['remixPolicy'], 'approval');
    expect(body['allowDownload'], false);
    expect(body['allowDuet'], true);
  });

  testWidgets('the creator approves a remix request with a share', (
    tester,
  ) async {
    final server = _DnaServer()
      ..incoming = [
        {
          'id': 'rq1',
          'kind': 'duet',
          'note': 'Please?',
          'status': 'pending',
          'sharePct': 10,
          'requester': _u('liam'),
          'source': {
            'id': 'v2',
            'caption': 'My stitch',
            'thumbnailUrl': null,
            'user': _u('ava'),
          },
        },
      ];
    await tester.pumpWidget(
      _app(server, const LineageScreen(videoId: 'v2'), me: 'ava'),
    );
    await _settle(tester);
    expect(find.text('Wants to duet: "Please?"'), findsOneWidget);
    await _tapVisible(tester, find.byKey(const Key('request_approve_rq1')));
    expect(find.textContaining('10%'), findsWidgets);
    await tester.tap(find.byKey(const Key('dna_dialog_ok')));
    await _settle(tester);
    expect(server.body('POST', '/dna/remix-requests/rq1/decide'), {
      'approve': true,
      'sharePct': 10,
    });
  });

  testWidgets('a person claims a video copies their FLIQ video', (
    tester,
  ) async {
    final server = _DnaServer();
    await tester.pumpWidget(
      _app(server, const LineageScreen(videoId: 'v2'), me: 'bob'),
    );
    await _settle(tester);
    await _tapVisible(tester, find.byKey(const Key('dna_claim_open')));
    await tester.enterText(
      find.byKey(const Key('claim_what')),
      'This is my routine, copied.',
    );
    await tester.enterText(
      find.byKey(const Key('claim_where')),
      'https://fliqapp.app/video/orig9',
    );
    final send = find.byKey(const Key('claim_send'));
    expect(
      tester.widget<FilledButton>(send).onPressed,
      isNull,
      reason: 'needs the promise first',
    );
    await tester.tap(find.byKey(const Key('claim_confirm')));
    await tester.pump();
    await tester.tap(send);
    await _settle(tester);
    expect(server.body('POST', '/videos/v2/dna/claims'), {
      'description': 'This is my routine, copied.',
      'originalVideoId': 'orig9',
      'confirm': true,
    });
  });

  testWidgets('the creator answers a claim on their video', (tester) async {
    final server = _DnaServer()
      ..claims = [
        {
          'id': 'cl1',
          'status': 'open',
          'description': 'This copies my dance.',
          'originalUrl': 'https://example.com',
          'originalVideoId': null,
          'counterText': null,
          'resolution': null,
          'claimant': _u('liam'),
          'video': {
            'id': 'v2',
            'caption': 'My stitch',
            'thumbnailUrl': null,
            'status': 'published',
            'user': _u('ava'),
          },
          'createdAt': '2026-12-18T10:00:00Z',
        },
      ];
    await tester.pumpWidget(
      _app(server, const LineageScreen(videoId: 'v2'), me: 'ava'),
    );
    await _settle(tester);
    expect(
      find.textContaining(
        '@liam claims this copies their work · waiting for the creator',
      ),
      findsOneWidget,
    );
    await _tapVisible(tester, find.byKey(const Key('claim_answer')));
    await tester.enterText(
      find.byKey(const Key('dna_field_1')),
      'I filmed this myself.',
    );
    await tester.tap(find.byKey(const Key('dna_dialog_ok')));
    await _settle(tester);
    expect(server.body('POST', '/dna/claims/cl1/counter'), {
      'text': 'I filmed this myself.',
    });
  });

  testWidgets('a viewer sends a gift to the video', (tester) async {
    final server = _DnaServer();
    await tester.pumpWidget(
      _app(server, const LineageScreen(videoId: 'v2'), me: 'bob'),
    );
    await _settle(tester);
    await tester.tap(find.byKey(const Key('dna_gift')));
    await _settle(tester);
    expect(find.text('🪙 500'), findsOneWidget);
    await tester.tap(find.byKey(const Key('video_gift_g1')));
    await _settle(tester);
    final body = server.body('POST', '/videos/v2/dna/gift');
    expect(body['giftId'], 'g1');
    expect(body['quantity'], 1);
    expect((body['requestId'] as String).length, greaterThanOrEqualTo(8));
    expect(find.text('🪙 490'), findsOneWidget);
  });

  testWidgets('Settings: credits waiting for an answer are listed', (
    tester,
  ) async {
    final server = _DnaServer();
    await tester.pumpWidget(_app(server, const DnaInboxScreen(), me: 'noah'));
    await _settle(tester);
    expect(find.byKey(const Key('my_credit_v2')), findsOneWidget);
    expect(
      find.textContaining('30% of gifts · waiting for your answer'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('my_credit_v2')));
    await _settle(tester);
    expect(find.byType(LineageScreen), findsOneWidget);
  });

  testWidgets(
    'every video has "Credits & lineage" and "Send a gift" in its menu',
    (tester) async {
      final server = _DnaServer();
      final video = FliqVideo.fromJson(videoJson('v2', author: 'ava'));
      await tester.pumpWidget(
        _app(
          server,
          Scaffold(body: VideoPage(video: video, isActive: true)),
          me: 'bob',
        ),
      );
      await _settle(tester);
      await tester.longPress(find.byType(VideoPage));
      await _settle(tester, 4);
      await tester.ensureVisible(find.byKey(const Key('more_gift')));
      expect(find.byKey(const Key('more_gift')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('more_dna')));
      await tester.tap(find.byKey(const Key('more_dna')));
      await _settle(tester);
      expect(find.byType(LineageScreen), findsOneWidget);
    },
  );
}
