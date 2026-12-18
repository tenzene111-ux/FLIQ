import 'dart:convert';
import 'dart:io';

import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/auth/fliq_user.dart';
import 'package:fliq_mobile/core/data/cocreate_api.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/models/cocreate.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/cocreate/co_project_screen.dart';
import 'package:fliq_mobile/features/cocreate/co_projects_screen.dart';
import 'package:fliq_mobile/features/cocreate/co_session.dart';
import 'package:fliq_mobile/features/create/draft_json.dart';
import 'package:fliq_mobile/features/create/drafts.dart';
import 'package:fliq_mobile/features/create/edit_draft.dart';
import 'package:fliq_mobile/features/create/editor_screen.dart';
import 'package:fliq_mobile/features/create/media_tools.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_media_tools.dart';
import '../../helpers/fake_server.dart';
import '../../helpers/in_memory_token_storage.dart';

Map<String, dynamic> _u(String name) =>
    userJson(id: 'id-$name', username: name);

const _r2 = 'https://r2.test/cocreate/id-ava';

/// A FLIQ server with one shared project ("p1", owned by ava, with noah
/// editing and liam commenting).
class _CoServer {
  final requests = <http.Request>[];
  late String me;
  int version = 3;
  Map<String, dynamic> doc = {
    'basePath': '$_r2/base.mp4',
    'baseSeconds': 5,
    'filterId': 'none',
    'texts': [],
    'stickers': [],
  };
  String myStatus = 'active';
  String myShare = 'none';
  bool conflictNext = false;
  bool suggestionClashes = false;
  int uploads = 0;

  String get myPermission => switch (me) {
    'ava' => 'owner',
    'noah' => 'editor',
    _ => 'commenter',
  };

  Map<String, dynamic> member(
    String name,
    String perm, {
    String status = 'active',
    int share = 0,
    String shareStatus = 'none',
  }) => {
    'user': _u(name),
    'permission': perm,
    'creditRole': name == 'noah' ? 'camera' : 'co_creator',
    'status': status,
    'sharePct': share,
    'shareStatus': shareStatus,
    'editingNow': name == 'noah',
    'joinedAt': '2026-12-18T10:00:00Z',
  };

  Map<String, dynamic> project({bool withDoc = true}) => {
    'id': 'p1',
    'title': 'Beach film',
    'status': 'active',
    'version': version,
    'videoId': null,
    'owner': _u('ava'),
    'me': {
      'permission': myPermission,
      'status': myStatus,
      'sharePct': myShare == 'none' ? 0 : 25,
      'shareStatus': myShare,
      'creditRole': 'co_creator',
    },
    'members': [
      member('ava', 'owner'),
      member('noah', 'editor', share: 30, shareStatus: 'accepted'),
      member('liam', 'commenter'),
    ],
    'ownerSharePct': 70,
    'openComments': 1,
    'pendingSuggestions': 1,
    'hasEdit': true,
    if (withDoc) 'doc': doc,
    'createdAt': '2026-12-18T10:00:00Z',
    'updatedAt': '2026-12-18T10:00:00Z',
  };

  late final client = MockClient((r) async {
    requests.add(r);
    http.Response json(Object body, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: {'content-type': 'application/json'},
    );
    if (r.url.host == 'upload.test') return http.Response('', 200);
    final path = r.url.path.replaceFirst('/api', '');
    final body = r.body.isEmpty ? <String, dynamic>{} : jsonDecode(r.body);
    if (path == '/uploads/direct') {
      uploads++;
      return json({
        'uploadUrl': 'https://upload.test/$uploads',
        'publicUrl': '$_r2/up$uploads.mp4',
        'mediaType': 'video',
      });
    }
    if (path == '/cocreate' && r.method == 'GET') {
      return json({
        'projects': [project(withDoc: false)],
        'invites': [
          {
            ...project(withDoc: false),
            'id': 'p2',
            'title': 'Song video',
            'me': {'permission': 'editor', 'status': 'invited'},
          },
        ],
      });
    }
    if (path == '/cocreate' && r.method == 'POST') {
      return json({
        'project': {...project(), 'title': body['title']},
      }, 201);
    }
    if (path == '/cocreate/p1' && r.method == 'GET') {
      return json({'project': project()});
    }
    if (path == '/cocreate/p1/join') {
      myStatus = 'active';
      return json({'project': project()});
    }
    if (path == '/cocreate/p1/doc' && r.method == 'GET') {
      final since = r.url.queryParameters['since'];
      if (since == '$version') {
        return json({
          'version': version,
          'changed': false,
          'editingNow': [_u('noah')],
        });
      }
      return json({
        'version': version,
        'changed': true,
        'doc': doc,
        'editingNow': [_u('noah')],
      });
    }
    if (path == '/cocreate/p1/doc' && r.method == 'PUT') {
      final mine = (body['doc'] as Map).cast<String, dynamic>();
      if (conflictNext) {
        conflictNext = false;
        return json({
          'error': 'Someone changed the same part at the same time.',
          'conflicts': [
            {
              'path': 'filterId',
              'label': 'the look',
              'mine': mine['filterId'],
              'theirs': 'mono',
            },
          ],
          'merged': {...mine, 'filterId': 'mono'},
          'version': version + 1,
          'doc': {...doc, 'filterId': 'mono'},
        }, 409);
      }
      version = version + 1;
      doc = mine;
      return json({'version': version, 'doc': doc, 'merged': false});
    }
    if (path == '/cocreate/p1/comments' && r.method == 'GET') {
      return json({
        'comments': [
          {
            'id': 'c1',
            'text': 'Cut the start?',
            'atSecond': 1.5,
            'version': 2,
            'resolved': false,
            'author': _u('liam'),
            'mine': false,
            'createdAt': '2026-12-18T10:00:00Z',
          },
        ],
      });
    }
    if (path == '/cocreate/p1/suggestions' && r.method == 'GET') {
      return json({
        'suggestions': [
          {
            'id': 's1',
            'note': 'Shorter',
            'summary': 'Changed the trim',
            'baseVersion': 2,
            'status': 'pending',
            'author': _u('liam'),
            'mine': me == 'liam',
            'decidedBy': null,
            'createdAt': '2026-12-18T10:00:00Z',
          },
        ],
      });
    }
    if (path == '/cocreate/p1/suggestions/s1/accept') {
      if (suggestionClashes && body['prefer'] == null) {
        return json({
          'error': 'This suggestion clashes with newer changes.',
          'conflicts': [
            {
              'path': 'filterId',
              'label': 'the look',
              'mine': 'cool',
              'theirs': 'mono',
            },
          ],
          'merged': doc,
          'version': version,
          'doc': doc,
        }, 409);
      }
      return json({'version': version + 1, 'doc': doc});
    }
    if (path == '/cocreate/p1/versions' && r.method == 'GET') {
      return json({
        'versions': [
          for (var v = version; v >= 0; v--)
            {
              'version': v,
              'summary': v == 0 ? 'Started the project' : 'Changed text',
              'author': _u('ava'),
              'current': v == version,
              'createdAt': '2026-12-18T10:00:00Z',
            },
        ],
      });
    }
    if (path.startsWith('/cocreate/p1/') && r.method != 'GET') {
      if (path.endsWith('/restore')) {
        return json({'version': version + 1, 'doc': doc});
      }
      if (path.endsWith('/share/answer')) {
        myShare = body['accept'] == true ? 'accepted' : 'declined';
      }
      return json({'project': project(), 'ok': true}, 200);
    }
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

FliqApi _apiFor(_CoServer server) => FliqApi(
  ApiClient(
    baseUrl: 'http://test/api',
    tokenStorage: InMemoryTokenStorage('tok-1'),
    client: server.client,
  ),
);

Widget _app(
  _CoServer server,
  Widget home, {
  required String me,
  MediaTools? tools,
}) {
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
      Provider<MediaTools>.value(value: tools ?? FakeMediaTools()),
      Provider<DraftStore>.value(
        value: FileDraftStore(
          () async => Directory.systemTemp.createTempSync('drafts'),
        ),
      ),
    ],
    child: MaterialApp(home: home),
  );
}

Future<void> _settle(WidgetTester tester, [int steps = 8]) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Lets real file reads and uploads finish (they don't run on the test clock).
Future<void> _real(WidgetTester tester, [int rounds = 12]) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await _settle(tester, 3);
  }
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await _settle(tester);
}

CoSession _session(
  _CoServer server,
  FakeMediaTools tools, {
  String me = 'ava',
}) {
  server.me = me;
  final api = _apiFor(server);
  return CoSession(
    api: api,
    project: CoProject.fromJson(server.project()),
    media: CoMedia(upload: api.uploadCoMedia, tools: tools),
    checkEvery: const Duration(hours: 1),
    saveAfter: const Duration(milliseconds: 10),
  );
}

void main() {
  setUp(CoMedia.forget);

  test('conflicts settle one by one: mine, theirs, or removed', () {
    final merged = <String, Object?>{
      'filterId': 'mono',
      'texts': [
        {'id': 't1', 'text': 'Theirs'},
        {'id': 't2', 'text': 'Keep'},
      ],
    };
    final conflicts = [
      CoConflict.fromJson({
        'path': 'filterId',
        'mine': 'warm',
        'theirs': 'mono',
      }),
      CoConflict.fromJson({
        'path': 'texts/t1',
        'mine': {'id': 't1', 'text': 'Mine'},
        'theirs': {'id': 't1', 'text': 'Theirs'},
      }),
      CoConflict.fromJson({
        'path': 'texts/t2',
        'mine': null,
        'theirs': {'id': 't2', 'text': 'Keep'},
      }),
    ];
    final out = settleConflicts(merged, conflicts, {
      'filterId': true,
      'texts/t1': true,
      'texts/t2': true,
    });
    expect(out['filterId'], 'warm');
    expect((out['texts'] as List).single, {'id': 't1', 'text': 'Mine'});
    final theirs = settleConflicts(merged, conflicts, const {});
    expect(theirs['filterId'], 'mono');
    expect((theirs['texts'] as List).length, 2);
    // The original is left alone.
    expect(merged['filterId'], 'mono');
  });

  test(
    'files are uploaded once on the way out and fetched on the way in',
    () async {
      final server = _CoServer()..me = 'ava';
      final tools = FakeMediaTools();
      final api = _apiFor(server);
      final media = CoMedia(upload: api.uploadCoMedia, tools: tools);
      final clip = await tools.tempPath('mp4');
      File(clip).writeAsBytesSync(List.filled(64, 1));
      final draft = <String, Object?>{
        'basePath': clip,
        'filterId': 'warm',
        'clips': [
          {'path': clip, 'seconds': 2},
        ],
        'texts': [
          {'id': 't1', 'text': '/not/a/file', 'ttsPath': null},
        ],
      };
      final shared = await media.toShared(draft);
      expect(shared['basePath'], '$_r2/up1.mp4');
      expect(((shared['clips'] as List).first as Map)['path'], '$_r2/up1.mp4');
      expect(server.uploads, 1, reason: 'the same clip is uploaded once');
      expect(((shared['texts'] as List).first as Map)['text'], '/not/a/file');
      expect(shared['filterId'], 'warm');

      final back = await media.toLocal({
        ...shared,
        'soundPath': '$_r2/song.m4a',
      });
      expect(back['basePath'], clip, reason: 'our own upload is already here');
      expect(tools.downloads, ['$_r2/song.m4a']);
      expect((back['soundPath'] as String).endsWith('.m4a'), isTrue);
    },
  );

  test('a change is saved with the version it started from', () async {
    final server = _CoServer();
    final tools = FakeMediaTools();
    final s = _session(server, tools);
    final clip = await tools.tempPath('mp4');
    File(clip).writeAsBytesSync(List.filled(64, 1));
    s.localChanged({'basePath': clip, 'filterId': 'warm'});
    expect(s.state, CoSync.saving);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await s.saveNow();
    final put = server.body('PUT', '/cocreate/p1/doc');
    expect(put['baseVersion'], 3);
    expect((put['doc'] as Map)['basePath'], '$_r2/up1.mp4');
    expect(s.version, 4);
    expect(s.state, CoSync.saved);

    // The same draft again isn't sent twice.
    final before = server.requests.length;
    s.localChanged({'basePath': clip, 'filterId': 'warm'});
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(server.requests.length, before);
    await s.close();
  });

  test('a clash asks which to keep, then saves the pick', () async {
    final server = _CoServer()..conflictNext = true;
    final tools = FakeMediaTools();
    final s = _session(server, tools);
    List<CoConflict>? asked;
    Map<String, Object?>? applied;
    s.onConflicts = (c) async {
      asked = c;
      return {'filterId': true};
    };
    s.onRemote = (local) async => applied = local;
    s.localChanged({'basePath': '$_r2/base.mp4', 'filterId': 'warm'});
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(asked!.single.label, 'the look');
    final put = server.body('PUT', '/cocreate/p1/doc');
    expect(put['baseVersion'], 4, reason: 'saved on top of the newer version');
    expect((put['doc'] as Map)['filterId'], 'warm');
    expect(s.state, CoSync.saved);
    expect(applied!['filterId'], 'warm');
    await s.close();
  });

  test('others\' changes come in, with who is editing', () async {
    final server = _CoServer();
    final tools = FakeMediaTools();
    final s = _session(server, tools);
    Map<String, Object?>? applied;
    s.onRemote = (local) async => applied = local;
    await s.checkNow();
    expect(server.last('GET', '/cocreate/p1/doc')!.url.queryParameters, {
      'since': '3',
      'editing': '1',
    });
    expect(applied, isNull, reason: 'nothing changed');
    expect(s.editingNow.single.username, 'noah');

    server
      ..version = 5
      ..doc = {...server.doc, 'filterId': 'mono', 'soundPath': '$_r2/s.mp3'};
    await s.checkNow();
    expect(s.version, 5);
    expect(applied!['filterId'], 'mono');
    expect((applied!['soundPath'] as String).startsWith('/'), isTrue);
    await s.close();
  });

  test('commenters suggest instead of saving', () async {
    final server = _CoServer();
    final s = _session(server, FakeMediaTools(), me: 'liam');
    expect(s.suggestOnly, isTrue);
    s.localChanged({'basePath': '$_r2/base.mp4', 'trimStart': 1});
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(server.last('PUT', '/cocreate/p1/doc'), isNull);
    await s.suggest('Shorter', {'basePath': '$_r2/base.mp4', 'trimStart': 1});
    final b = server.body('POST', '/cocreate/p1/suggestions');
    expect(b['note'], 'Shorter');
    expect(b['baseVersion'], 3);
    await s.close();
  });

  testWidgets('projects and invites are listed, and a new one opens', (
    tester,
  ) async {
    final server = _CoServer();
    await tester.pumpWidget(_app(server, const CoProjectsScreen(), me: 'ava'));
    await _settle(tester);
    expect(find.text('Invites'), findsOneWidget);
    expect(find.text('Song video'), findsOneWidget);
    expect(find.text('Invited as editor'), findsOneWidget);
    expect(find.text('Beach film'), findsOneWidget);

    await _tap(tester, find.byKey(const Key('co_new')));
    await tester.enterText(find.byKey(const Key('co_new_title')), 'Dance');
    await _tap(tester, find.byKey(const Key('co_new_title_ok')));
    expect(server.body('POST', '/cocreate'), {'title': 'Dance'});
    expect(find.byType(CoProjectScreen), findsOneWidget);
  });

  testWidgets('an invite can be joined', (tester) async {
    final server = _CoServer()..myStatus = 'invited';
    await tester.pumpWidget(
      _app(server, const CoProjectScreen(projectId: 'p1'), me: 'noah'),
    );
    await _settle(tester);
    expect(
      find.textContaining('invited you to make "Beach film"'),
      findsOneWidget,
    );
    await _tap(tester, find.byKey(const Key('co_join')));
    expect(server.body('POST', '/cocreate/p1/join'), {'accept': true});
    expect(find.byKey(const Key('co_tab_people')), findsOneWidget);
  });

  testWidgets('the owner sees people, shares, and invites someone', (
    tester,
  ) async {
    final server = _CoServer();
    await tester.pumpWidget(
      _app(server, const CoProjectScreen(projectId: 'p1'), me: 'ava'),
    );
    await _settle(tester);
    expect(find.textContaining('@noah editing now'), findsOneWidget);
    expect(find.textContaining('keeps 70%'), findsOneWidget);
    expect(find.textContaining('30% agreed'), findsOneWidget);
    expect(find.text('Open the edit'), findsOneWidget);

    await _tap(tester, find.byKey(const Key('co_invite')));
    await tester.enterText(find.byKey(const Key('co_invite_username')), '@mia');
    await _tap(tester, find.byKey(const Key('co_invite_perm_commenter')));
    await _tap(tester, find.byKey(const Key('co_invite_send')));
    expect(server.body('POST', '/cocreate/p1/members'), {
      'username': 'mia',
      'permission': 'commenter',
      'creditRole': 'co_creator',
    });

    await _tap(tester, find.byKey(const Key('co_member_menu_id-liam')));
    await _tap(tester, find.text('Offer a gift share'));
    await tester.enterText(find.byKey(const Key('co_share_pct')), '20');
    await _tap(tester, find.byKey(const Key('co_share_pct_ok')));
    expect(server.body('POST', '/cocreate/p1/members/id-liam/share'), {
      'sharePct': 20,
    });
  });

  testWidgets('an offered share can be agreed to', (tester) async {
    final server = _CoServer()..myShare = 'proposed';
    await tester.pumpWidget(
      _app(server, const CoProjectScreen(projectId: 'p1'), me: 'noah'),
    );
    await _settle(tester);
    expect(find.textContaining('offered you 25%'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('co_share_yes')));
    expect(server.body('POST', '/cocreate/p1/share/answer'), {'accept': true});
    expect(find.textContaining('offered you'), findsNothing);
  });

  testWidgets('a clashing suggestion asks which side wins', (tester) async {
    final server = _CoServer()..suggestionClashes = true;
    await tester.pumpWidget(
      _app(server, const CoProjectScreen(projectId: 'p1'), me: 'noah'),
    );
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('co_tab_suggestions')));
    expect(find.text('Changed the trim'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('co_take_s1')));
    expect(find.textContaining('Both changed the look'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('co_prefer_suggestion')));
    expect(server.body('POST', '/cocreate/p1/suggestions/s1/accept'), {
      'prefer': 'suggestion',
    });
  });

  testWidgets('history lists versions and an editor restores one', (
    tester,
  ) async {
    final server = _CoServer();
    await tester.pumpWidget(
      _app(server, const CoProjectScreen(projectId: 'p1'), me: 'noah'),
    );
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('co_tab_history')));
    expect(find.text('Started the project'), findsOneWidget);
    expect(find.byKey(const Key('co_restore_3')), findsNothing);
    await _tap(tester, find.byKey(const Key('co_restore_2')));
    await _tap(tester, find.byKey(const Key('co_confirm')));
    expect(server.last('POST', '/cocreate/p1/versions/2/restore'), isNotNull);
  });

  testWidgets('comments show their moment and can be added', (tester) async {
    final server = _CoServer();
    await tester.pumpWidget(
      _app(server, const CoProjectScreen(projectId: 'p1'), me: 'liam'),
    );
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('co_tab_comments')));
    expect(find.text('Cut the start?'), findsOneWidget);
    expect(find.textContaining('at 0:01'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('co_comment_new')));
    await tester.enterText(
      find.byKey(const Key('co_comment_input')),
      'Love it',
    );
    await _tap(tester, find.byKey(const Key('co_comment_input_ok')));
    expect(server.body('POST', '/cocreate/p1/comments'), {'text': 'Love it'});
    // Commenters can't edit.
    expect(find.text('Open to suggest changes'), findsOneWidget);
  });

  testWidgets('the shared editor saves changes and shows others\' edits', (
    tester,
  ) async {
    final server = _CoServer();
    final tools = FakeMediaTools();
    final base = await tools.tempPath('mp4');
    File(base).writeAsBytesSync(List.filled(16, 0));
    final s = _session(server, tools);
    final draft = EditDraft(basePath: base, baseSeconds: 5);
    await tester.pumpWidget(
      _app(
        server,
        EditorScreen(draft: draft, session: s),
        me: 'ava',
        tools: tools,
      ),
    );
    await _settle(tester);
    expect(find.text('Next'), findsOneWidget, reason: 'the owner posts it');

    await tester.tap(find.byKey(const Key('tool_stickers')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sticker_🔥')));
    await _real(tester);
    // Opening it saved the starting edit (v4), then the sticker (v5).
    final put = server.body('PUT', '/cocreate/p1/doc');
    expect(put['baseVersion'], 4);
    final sent = (put['doc'] as Map).cast<String, dynamic>();
    expect((sent['stickers'] as List).single['emoji'], '🔥');
    expect(sent['basePath'], startsWith(_r2), reason: 'the clip was uploaded');
    expect(find.textContaining('Saved · v5'), findsOneWidget);
    expect(find.byKey(const Key('co_here_id-noah')), findsOneWidget);

    // Noah adds a text on his phone.
    server
      ..version = 6
      ..doc = {
        ...sent,
        'texts': [
          {'id': 'n1', 'text': 'From Noah', 'x': 0.5, 'y': 0.4},
        ],
      };
    await tester.runAsync(s.checkNow);
    await _real(tester);
    expect(draft.texts.single.text, 'From Noah');
    expect(draft.stickers.single.emoji, '🔥');
    expect(find.textContaining('Saved · v6'), findsOneWidget);

    // A comment at the current moment.
    await _tap(tester, find.byKey(const Key('co_comments')));
    expect(find.text('Cut the start?'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('co_comment_text')), 'Nice');
    await _tap(tester, find.byKey(const Key('co_comment_send')));
    final c = server.body('POST', '/cocreate/p1/comments');
    expect(c['text'], 'Nice');
    expect(c['atSecond'], 0);
    await tester.pumpWidget(const SizedBox());
    await _settle(tester);
  });

  testWidgets('an editor\'s Next is Done, a commenter\'s is Suggest', (
    tester,
  ) async {
    final server = _CoServer();
    final tools = FakeMediaTools();
    final base = await tools.tempPath('mp4');
    File(base).writeAsBytesSync(List.filled(16, 0));
    for (final (who, label) in [('noah', 'Done'), ('liam', 'Suggest')]) {
      final s = _session(server, tools, me: who);
      final draft = draftFromJson({'basePath': base, 'baseSeconds': 5});
      await tester.pumpWidget(
        _app(
          server,
          EditorScreen(draft: draft, session: s),
          me: who,
          tools: tools,
        ),
      );
      await _settle(tester);
      expect(find.text(label), findsOneWidget);
      if (who == 'liam') {
        expect(find.text('Suggesting'), findsOneWidget);
        await _tap(tester, find.byKey(const Key('editor_next')));
        await tester.enterText(find.byKey(const Key('suggest_note')), 'Try it');
        await _tap(tester, find.byKey(const Key('suggest_send')));
        await _real(tester);
        expect(
          server.body('POST', '/cocreate/p1/suggestions')['note'],
          'Try it',
        );
      }
      await tester.pumpWidget(const SizedBox());
      await _settle(tester);
    }
  });
}
