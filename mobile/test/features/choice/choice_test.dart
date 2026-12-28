import 'dart:convert';

import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/auth/fliq_user.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/data/uploads_api.dart';
import 'package:fliq_mobile/core/models/choice.dart';
import 'package:fliq_mobile/core/models/video.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/choice/choice_analytics.dart';
import 'package:fliq_mobile/features/choice/choice_editor.dart';
import 'package:fliq_mobile/features/choice/choice_player.dart';
import 'package:fliq_mobile/features/feed/video_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/fake_video_player.dart';
import '../../helpers/in_memory_token_storage.dart';

/// A small FLIQ server with one branching story:
/// start ── "Go left" ──▶ left ── "Open the door" ──▶ door (ending)
///       └─ "Go right" ─▶ right (ending)
class _ChoiceServer {
  final requests = <http.Request>[];
  Map<String, dynamic>? progress;
  bool hasStory = true;
  Map<String, Map<String, dynamic>> scenes = {
    'right': {'videoId': 'right', 'endingTitle': 'The quiet ending'},
    'door': {'videoId': 'door', 'endingTitle': 'The big reveal'},
  };
  final picks = {'c-left': 3, 'c-right': 1, 'c-door': 0};
  Map<String, dynamic>? saved;

  static Map<String, dynamic> clip(
    String id, {
    String author = 'bob',
    int choices = 0,
  }) => {
    ...videoJson(id, author: author),
    'caption': 'Clip $id',
    'choiceCount': choices,
    'status': id == 'start' ? 'published' : 'branch',
  };

  Map<String, dynamic> story({String author = 'bob'}) => {
    'rootId': 'start',
    'isMine': author == 'alice',
    'clips': [
      clip('start', author: author, choices: 2),
      clip('left', author: author, choices: 1),
      clip('right', author: author),
      clip('door', author: author),
    ],
    'choices': [
      {
        'id': 'c-left',
        'from': 'start',
        'to': 'left',
        'label': 'Go left',
        'picks': picks['c-left'],
      },
      {
        'id': 'c-right',
        'from': 'start',
        'to': 'right',
        'label': 'Go right',
        'picks': picks['c-right'],
      },
      {
        'id': 'c-door',
        'from': 'left',
        'to': 'door',
        'label': 'Open the door',
        'picks': picks['c-door'],
      },
    ],
    'scenes': scenes.values.toList(),
    'myPicks': [],
    'progress': progress,
  };

  String author = 'bob';

  late final client = MockClient((r) async {
    requests.add(r);
    http.Response json(Object body, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: {'content-type': 'application/json'},
    );
    final path = r.url.path.replaceFirst('/api', '');
    if (path.endsWith('/choices/pick')) {
      final id = (jsonDecode(r.body) as Map)['choiceId'] as String;
      picks[id] = (picks[id] ?? 0) + 1;
      final to = {'c-left': 'left', 'c-right': 'right', 'c-door': 'door'}[id]!;
      final from = id == 'c-door' ? 'left' : 'start';
      return json({
        'next': to,
        'counts': [
          for (final e in picks.entries)
            if ((e.key == 'c-door') == (from == 'left'))
              {'id': e.key, 'picks': e.value},
        ],
      });
    }
    if (path.endsWith('/choices/progress')) {
      final body = jsonDecode(r.body) as Map;
      return json({
        'progress': {
          'currentVideoId': body['videoId'] ?? 'start',
          'path': [],
          'completedAt': body['action'] == 'end'
              ? '2026-12-18T00:00:00Z'
              : null,
          'endingVideoId': body['action'] == 'end' ? body['videoId'] : null,
        },
      });
    }
    if (path.endsWith('/choices/analytics')) {
      return json({
        'analytics': {
          'started': 10,
          'finished': 6,
          'completionRate': 60,
          'replays': 2,
          'endings': [
            {'videoId': 'right', 'title': 'The quiet ending', 'reached': 2},
            {'videoId': 'door', 'title': 'The big reveal', 'reached': 4},
          ],
          'choices': [
            {
              'id': 'c-left',
              'from': 'start',
              'to': 'left',
              'label': 'Go left',
              'picks': 7,
            },
            {
              'id': 'c-right',
              'from': 'start',
              'to': 'right',
              'label': 'Go right',
              'picks': 3,
            },
          ],
          'stoppedAt': [
            {'videoId': 'left', 'people': 4},
          ],
        },
      });
    }
    if (path.endsWith('/choices') && r.method == 'GET') {
      return hasStory
          ? json({'story': story(author: author)})
          : json({'error': 'none'}, 404);
    }
    if (path.endsWith('/choices') && r.method == 'PUT') {
      saved = jsonDecode(r.body) as Map<String, dynamic>;
      final choices = (saved!['choices'] as List).cast<Map>();
      return json({
        'story': {
          'rootId': 'start',
          'isMine': true,
          'clips': [
            clip('start', author: 'alice', choices: choices.length),
            for (final c in choices) clip(c['to'] as String, author: 'alice'),
          ],
          'choices': [
            for (var i = 0; i < choices.length; i++)
              {...choices[i], 'id': 'saved$i', 'picks': 0},
          ],
          'scenes': saved!['scenes'],
          'myPicks': [],
          'progress': null,
        },
      });
    }
    if (path == '/uploads/direct') return json({'error': 'off'}, 404);
    if (path == '/videos' && r.method == 'POST') {
      return json({
        'video': {
          ...clip('newclip', author: 'alice'),
          'status': 'branch',
          'caption': 'Swim',
        },
      }, 201);
    }
    if (path == '/videos/start/view') return json({'ok': true});
    return json({'error': 'not found: ${r.method} $path'}, 404);
  });

  List<String> get paths => [
    for (final r in requests) '${r.method} ${r.url.path}',
  ];
}

Future<void> _settle(WidgetTester tester, [int steps = 10]) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Widget _app(_ChoiceServer server, Widget home, {String me = 'alice'}) {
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
  )..user = FliqUser(
    id: me == 'alice' ? 'u1' : 'id-$me',
    username: me,
    displayName: me,
  );
  return MultiProvider(
    providers: [
      Provider<FliqApi>.value(value: FliqApi(api)),
      Provider<UploadsApi>.value(value: UploadsApi(api)),
      ChangeNotifierProvider<AuthState>.value(value: auth),
      Provider<ChoiceClipSource>.value(
        value: ChoiceClipSource(
          pickVideo: () async => UploadFile(
            name: 'swim.mp4',
            contentType: 'video/mp4',
            length: 4,
            open: () => Stream.value([1, 2, 3, 4]),
          ),
        ),
      ),
    ],
    child: MaterialApp(home: home),
  );
}

/// Moves the newest player to [seconds] and lets the controller notice.
Future<void> _seekNewest(
  WidgetTester tester,
  FakeVideoPlayer fake,
  int seconds,
) async {
  final created = [
    for (final c in fake.calls)
      if (c.startsWith('play ')) int.parse(c.split(' ')[1]),
  ];
  final newest = created.reduce((a, b) => a > b ? a : b);
  fake.positions[newest] = Duration(seconds: seconds);
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  late FakeVideoPlayer fake;
  setUp(() => fake = FakeVideoPlayer.install());

  group('watching a story', () {
    testWidgets(
      'choices show at the end, picks show like a poll, and the ending names itself',
      (tester) async {
        final server = _ChoiceServer();
        await tester.pumpWidget(
          _app(server, const ChoicePlayerScreen(videoId: 'start')),
        );
        await _settle(tester);
        expect(
          server.paths,
          contains('POST /api/videos/start/choices/progress'),
        );
        expect(find.byKey(const Key('choice_panel')), findsNothing);

        await _seekNewest(tester, fake, 10);
        expect(find.byKey(const Key('choice_panel')), findsOneWidget);
        expect(find.text('Go left'), findsOneWidget);
        expect(find.text('Go right'), findsOneWidget);

        await tester.tap(find.byKey(const Key('choice_c-left')));
        await tester.pump(const Duration(milliseconds: 200));
        // 4 of 5 people picked left (with this pick).
        expect(find.byKey(const Key('choice_share_c-left')), findsOneWidget);
        expect(find.text('80%'), findsOneWidget);
        expect(server.paths, contains('POST /api/videos/start/choices/pick'));

        await _settle(tester, 20);
        expect(find.text('Interactive story · Part 2'), findsOneWidget);
        await _seekNewest(tester, fake, 10);
        await tester.tap(find.byKey(const Key('choice_c-door')));
        await _settle(tester, 20);
        expect(find.text('Interactive story · Part 3'), findsOneWidget);

        await _seekNewest(tester, fake, 10);
        await _settle(tester, 3);
        expect(find.byKey(const Key('choice_ending')), findsOneWidget);
        expect(find.text('The big reveal'), findsOneWidget);
        expect(
          find.textContaining('Your path: Go left, then Open the door'),
          findsOneWidget,
        );
        final end = server.requests.lastWhere(
          (r) => r.url.path.endsWith('/progress'),
        );
        expect(jsonDecode(end.body), {'action': 'end', 'videoId': 'door'});

        await tester.tap(find.byKey(const Key('choice_play_again')));
        await _settle(tester);
        final again = server.requests.lastWhere(
          (r) => r.url.path.endsWith('/progress'),
        );
        expect((jsonDecode(again.body) as Map)['action'], 'restart');
        expect(find.text('Interactive story · Part 1'), findsOneWidget);
      },
    );

    testWidgets('a countdown picks the default choice when time runs out', (
      tester,
    ) async {
      final server = _ChoiceServer()
        ..scenes['start'] = {
          'videoId': 'start',
          'countdown': 3,
          'defaultTo': 'right',
        };
      await tester.pumpWidget(
        _app(server, const ChoicePlayerScreen(videoId: 'start')),
      );
      await _settle(tester);
      await _seekNewest(tester, fake, 10);
      expect(find.byKey(const Key('choice_countdown')), findsOneWidget);
      expect(find.text('3s'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('2s'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 100));
      final pick = server.requests.lastWhere(
        (r) => r.url.path.endsWith('/pick'),
      );
      expect(jsonDecode(pick.body), {'choiceId': 'c-right'});
      await _settle(tester, 20);
      await _seekNewest(tester, fake, 10);
      await _settle(tester, 3);
      expect(find.text('The quiet ending'), findsOneWidget);
    });

    testWidgets('timed choices show part-way, while the clip keeps playing', (
      tester,
    ) async {
      final server = _ChoiceServer()
        ..scenes['start'] = {'videoId': 'start', 'showAt': 4};
      await tester.pumpWidget(
        _app(server, const ChoicePlayerScreen(videoId: 'start')),
      );
      await _settle(tester);
      await _seekNewest(tester, fake, 2);
      expect(find.byKey(const Key('choice_panel')), findsNothing);
      final pausesBefore = fake.calls.where((c) => c == 'pause 0').length;
      await _seekNewest(tester, fake, 5);
      expect(find.byKey(const Key('choice_panel')), findsOneWidget);
      expect(fake.calls.where((c) => c == 'pause 0').length, pausesBefore);
    });

    testWidgets('carries on where the viewer left off, or starts over', (
      tester,
    ) async {
      final server = _ChoiceServer()
        ..progress = {
          'currentVideoId': 'left',
          'path': ['c-left'],
          'completedAt': null,
          'endingVideoId': null,
        };
      await tester.pumpWidget(
        _app(server, const ChoicePlayerScreen(videoId: 'start')),
      );
      await _settle(tester);
      expect(find.byKey(const Key('choice_resume')), findsOneWidget);
      expect(find.textContaining("You've made 1 choice"), findsOneWidget);
      await tester.tap(find.byKey(const Key('choice_continue')));
      await _settle(tester);
      expect(find.text('Interactive story · Part 2'), findsOneWidget);
    });

    testWidgets('starting over saves a restart', (tester) async {
      final server = _ChoiceServer()
        ..progress = {
          'currentVideoId': 'left',
          'path': ['c-left'],
          'completedAt': null,
          'endingVideoId': null,
        };
      await tester.pumpWidget(
        _app(server, const ChoicePlayerScreen(videoId: 'start')),
      );
      await _settle(tester);
      await tester.tap(find.byKey(const Key('choice_start_over')));
      await _settle(tester);
      final r = server.requests.lastWhere(
        (r) => r.url.path.endsWith('/progress'),
      );
      expect((jsonDecode(r.body) as Map)['action'], 'restart');
      expect(find.text('Interactive story · Part 1'), findsOneWidget);
    });

    testWidgets('a missing story says so', (tester) async {
      final server = _ChoiceServer()..hasStory = false;
      await tester.pumpWidget(
        _app(server, const ChoicePlayerScreen(videoId: 'start')),
      );
      await _settle(tester);
      expect(find.byKey(const Key('choice_error')), findsOneWidget);
    });
  });

  group('in the feed', () {
    testWidgets('an interactive video shows its badge and choices at the end', (
      tester,
    ) async {
      final server = _ChoiceServer();
      final video = FliqVideo.fromJson(_ChoiceServer.clip('start', choices: 2));
      await tester.pumpWidget(
        _app(server, Scaffold(body: VideoPage(video: video, isActive: true))),
      );
      await _settle(tester);
      expect(find.byKey(const Key('choice_chip')), findsOneWidget);
      // It stops at the end for the choices instead of looping.
      expect(fake.looping.values, contains(false));

      await _seekNewest(tester, fake, 10);
      await _settle(tester, 3);
      expect(find.byKey(const Key('feed_choices')), findsOneWidget);
      await tester.tap(find.byKey(const Key('feed_choice_c-right')));
      await _settle(tester);
      expect(server.paths, contains('POST /api/videos/start/choices/pick'));
      expect(find.byType(ChoicePlayerScreen), findsOneWidget);
      expect(find.text('Interactive story · Part 2'), findsOneWidget);
    });

    testWidgets('the creator can make a video interactive from its menu', (
      tester,
    ) async {
      final server = _ChoiceServer()..hasStory = false;
      final video = FliqVideo.fromJson(
        _ChoiceServer.clip('start', author: 'alice'),
      );
      await tester.pumpWidget(
        _app(server, Scaffold(body: VideoPage(video: video, isActive: true))),
      );
      await _settle(tester);
      expect(find.byKey(const Key('choice_chip')), findsNothing);
      await tester.longPress(find.byType(VideoPage));
      await _settle(tester, 4);
      await tester.ensureVisible(find.byKey(const Key('more_choice_story')));
      expect(find.text('Make it interactive'), findsOneWidget);
      await tester.tap(find.byKey(const Key('more_choice_story')));
      await _settle(tester);
      expect(find.byType(ChoiceEditorScreen), findsOneWidget);
    });
  });

  group('the creator', () {
    void tall(WidgetTester tester) {
      tester.view.physicalSize = const Size(1170, 2532);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
    }

    testWidgets('builds a story: a new clip, a countdown and a named ending', (
      tester,
    ) async {
      tall(tester);
      final server = _ChoiceServer()..hasStory = false;
      final root = FliqVideo.fromJson(
        _ChoiceServer.clip('start', author: 'alice'),
      );
      await tester.pumpWidget(_app(server, ChoiceEditorScreen(root: root)));
      await _settle(tester);
      expect(find.text('No choices yet'), findsOneWidget);

      await tester.tap(find.byKey(const Key('scene_add_start')));
      await _settle(tester, 4);
      await tester.enterText(
        find.byKey(const Key('choice_label_field')),
        'Jump in the lake',
      );
      await tester.tap(find.byKey(const Key('choice_label_ok')));
      await _settle(tester, 4);
      await tester.tap(find.byKey(const Key('choice_new_clip')));
      await _settle(tester);
      // Posted as a story clip.
      final post = server.requests.firstWhere(
        (r) => r.url.path == '/api/videos',
      );
      expect(post.body, contains('branch'));
      expect(find.text('“Jump in the lake”'), findsOneWidget);
      expect(find.byKey(const Key('scene_newclip')), findsOneWidget);

      await tester.tap(find.byKey(const Key('scene_countdown_start')));
      await _settle(tester, 4);
      await tester.tap(find.byKey(const Key('countdown_2'))); // 10s
      await _settle(tester, 4);
      expect(find.text('10s to choose'), findsOneWidget);
      expect(find.byKey(const Key('scene_default_start')), findsOneWidget);

      await tester.tap(find.byKey(const Key('scene_ending_newclip')));
      await _settle(tester, 4);
      await tester.enterText(
        find.byKey(const Key('ending_title_field')),
        'Splash!',
      );
      await tester.tap(find.byKey(const Key('choice_label_ok')));
      await _settle(tester, 4);
      expect(find.text('Ending: Splash!'), findsOneWidget);

      await tester.tap(find.byKey(const Key('choice_save')));
      await _settle(tester);
      final saved = server.saved!;
      expect(saved['choices'], [
        {'from': 'start', 'to': 'newclip', 'label': 'Jump in the lake'},
      ]);
      final scenes = (saved['scenes'] as List).cast<Map>();
      expect(
        scenes.firstWhere((s) => s['videoId'] == 'start')['countdown'],
        10,
      );
      expect(
        scenes.firstWhere((s) => s['videoId'] == 'newclip')['endingTitle'],
        'Splash!',
      );
      expect(
        find.text('Story saved. Viewers see the choices now.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('choice_stats')), findsOneWidget);
    });

    testWidgets('removing a choice removes everything after it', (
      tester,
    ) async {
      tall(tester);
      final server = _ChoiceServer()..author = 'alice';
      final root = FliqVideo.fromJson(
        _ChoiceServer.clip('start', author: 'alice', choices: 2),
      );
      await tester.pumpWidget(_app(server, ChoiceEditorScreen(root: root)));
      await _settle(tester);
      expect(find.byKey(const Key('scene_door')), findsOneWidget);
      await tester.tap(find.byKey(const Key('edge_remove_left')));
      await _settle(tester, 3);
      expect(find.byKey(const Key('scene_left')), findsNothing);
      expect(find.byKey(const Key('scene_door')), findsNothing);
      await tester.tap(find.byKey(const Key('choice_save')));
      await _settle(tester);
      expect(server.saved!['choices'], [
        {'from': 'start', 'to': 'right', 'label': 'Go right'},
      ]);
    });

    testWidgets('sees how the story is doing', (tester) async {
      final server = _ChoiceServer()..author = 'alice';
      final story = ChoiceStory.fromJson(server.story(author: 'alice'));
      await tester.pumpWidget(
        _app(server, ChoiceAnalyticsScreen(story: story)),
      );
      await _settle(tester);
      expect(find.byKey(const Key('stat_started')), findsOneWidget);
      expect(find.text('60%'), findsOneWidget);
      expect(find.text('The big reveal'), findsOneWidget);
      expect(find.text('7 · 70%'), findsOneWidget);
      expect(find.text('After “Go left”'), findsOneWidget);
    });
  });
}
