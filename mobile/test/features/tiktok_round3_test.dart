import 'dart:convert';
import 'dart:io';

import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/data/uploads_api.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/create/post_queue.dart';
import 'package:fliq_mobile/features/create/post_screen.dart';
import 'package:fliq_mobile/features/create/schedule.dart';
import 'package:fliq_mobile/features/create/scheduled_posts_screen.dart';
import 'package:fliq_mobile/features/feed/comment_media.dart';
import 'package:fliq_mobile/features/feed/video_page.dart';
import 'package:fliq_mobile/features/profile/profile_screen.dart';
import 'package:fliq_mobile/features/playlists/playlists.dart';
import 'package:fliq_mobile/core/ui/fliq_theme.dart';
import 'package:fliq_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../helpers/fake_server.dart';
import '../helpers/fake_video_player.dart';
import '../helpers/in_memory_token_storage.dart';

// Auto scroll, playlists, scheduled posts, photo and sticker comments, and
// managing your own posts.

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

ApiClient _client(FakeFliqServer server) {
  final storage = InMemoryTokenStorage('tok-1');
  return ApiClient(
    baseUrl: 'http://test/api',
    tokenStorage: storage,
    client: server.client,
  );
}

Future<void> _openApp(
  WidgetTester tester,
  FakeFliqServer server, {
  PickCommentPhoto? pickPhoto,
}) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final app = FliqApp(
    tokenStorage: InMemoryTokenStorage('tok-1'),
    apiClient: _client(server),
  );
  await tester.pumpWidget(
    pickPhoto == null
        ? app
        : Provider<PickCommentPhoto>.value(value: pickPhoto, child: app),
  );
  await _settle(tester);
}

/// Pumps [screen] on its own, signed in to [server].
Future<void> _openScreen(
  WidgetTester tester,
  FakeFliqServer server,
  Widget screen,
) async {
  await tester.pumpWidget(
    Provider<FliqApi>(
      create: (_) => FliqApi(_client(server)),
      child: MaterialApp(home: screen),
    ),
  );
  await _settle(tester);
}

Finder _playing() => find.byType(VideoPage).hitTestable().first;

String _playingId(WidgetTester tester) =>
    tester.widgetList<VideoPage>(find.byType(VideoPage)).firstWhere((p) => p.isActive).video.id;

int _active(FakeVideoPlayer p) =>
    int.parse(p.calls.lastWhere((c) => c.startsWith('play ')).split(' ')[1]);

Future<void> _menu(WidgetTester tester, String key) async {
  await tester.longPressAt(tester.getCenter(_playing()));
  await _settle(tester);
  await tester.ensureVisible(find.byKey(Key(key)));
  await _settle(tester);
  await tester.tap(find.byKey(Key(key)));
  await _settle(tester);
}

Future<void> _openComments(WidgetTester tester) async {
  await tester.tap(find.bySemanticsLabel(RegExp(r'^Comments')).first);
  await _settle(tester);
}

Map<String, dynamic> _body(FakeFliqServer s, String method, String path) =>
    jsonDecode(s.hits(method, path).last.body) as Map<String, dynamic>;

void main() {
  late FakeVideoPlayer player;
  // The real font, so text takes the room it does on a phone.
  setUpAll(() async {
    final font = FontLoader('Outfit');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      font.addFont(rootBundle.load('assets/fonts/Outfit-$w.ttf'));
    }
    await font.load();
  });
  setUp(() {
    player = FakeVideoPlayer.install();
    feedMuted.value = false;
    feedSpeed.value = 1;
    feedAutoScroll.value = false;
  });
  tearDown(() => feedAutoScroll.value = false);

  group('auto scroll', () {
    testWidgets('goes to the next video when one ends', (tester) async {
      await _openApp(tester, FakeFliqServer());
      expect(_playingId(tester), 'v1');
      final first = _active(player);
      expect(player.looping[first], isTrue);

      await _menu(tester, 'more_auto_scroll');
      expect(feedAutoScroll.value, isTrue);
      expect(player.looping[first], isFalse);

      player.complete(first);
      await _settle(tester);
      expect(_playingId(tester), 'v2');
    });

    testWidgets('replays instead while comments are open', (tester) async {
      await _openApp(tester, FakeFliqServer());
      feedAutoScroll.value = true;
      await _settle(tester);
      final first = _active(player);
      await _openComments(tester);
      player.complete(first);
      await _settle(tester);
      expect(_playingId(tester), 'v1');
      expect(player.calls, contains('seek $first 0'));
      expect(player.calls.last, 'play $first');
    });

    testWidgets('the last video plays again', (tester) async {
      await _openApp(tester, FakeFliqServer());
      feedAutoScroll.value = true;
      for (var i = 0; i < 3; i++) {
        await _settle(tester);
        player.complete(_active(player));
      }
      await _settle(tester);
      expect(_playingId(tester), 'v3');
      expect(player.calls.last, startsWith('play '));
    });
  });

  group('comments', () {
    testWidgets('send a sticker', (tester) async {
      final server = FakeFliqServer();
      await _openApp(tester, server);
      await _openComments(tester);
      await tester.tap(find.byKey(const Key('comment_stickers')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('sticker_fire')));
      await _settle(tester);
      expect(find.byKey(const Key('comment_attachment')), findsOneWidget);
      await tester.tap(find.byKey(const Key('comment_send')));
      await _settle(tester);
      expect(_body(server, 'POST', '/comments'), {
        'text': '',
        'sticker': 'fire',
      });
      expect(find.byKey(const Key('comment_attachment')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('comment_c9')),
          matching: find.byType(CommentSticker),
        ),
        findsOneWidget,
      );
    });

    testWidgets('send a photo with words', (tester) async {
      final server = FakeFliqServer();
      await _openApp(
        tester,
        server,
        pickPhoto: () async => XFile.fromData(
          Uint8List.fromList([1, 2, 3]),
          path: 'me.png',
        ),
      );
      await _openComments(tester);
      await tester.tap(find.byKey(const Key('comment_photo')));
      await _settle(tester);
      expect(find.byKey(const Key('comment_attachment')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('comment_input')), 'Me too');
      await tester.tap(find.byKey(const Key('comment_send')));
      await _settle(tester);
      expect(_body(server, 'POST', '/uploads/direct'), {
        'kind': 'comment',
        'contentType': 'image/png',
      });
      expect(_body(server, 'POST', '/comments'), {
        'text': 'Me too',
        'photoUrl': 'https://media.test/comments/u1/1.jpg',
      });
      expect(find.byKey(const Key('comment_photo_c9')), findsOneWidget);
    });

    test('every sticker has its picture, here and on the website', () {
      for (final id in commentStickers.keys) {
        final app = File('assets/stickers/$id.svg');
        final site = File('../public/stickers/$id.svg');
        expect(app.existsSync(), isTrue, reason: id);
        expect(site.readAsStringSync(), app.readAsStringSync(), reason: id);
      }
      final server = File('../src/lib/comment-media.ts').readAsStringSync();
      for (final id in commentStickers.keys) {
        expect(server, contains('"$id"'));
      }
    });
  });

  group('playlists', () {
    testWidgets('make one from your profile', (tester) async {
      final server = FakeFliqServer();
      await _openApp(tester, server);
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .push(
            MaterialPageRoute<void>(
              builder: (_) => const ProfileScreen(username: 'alice'),
            ),
          );
      await _settle(tester);
      await tester.tap(find.byKey(const Key('playlist_new')).last);
      await _settle(tester);
      await tester.enterText(find.byKey(const Key('playlist_name')), 'Trips');
      await tester.tap(find.byKey(const Key('playlist_name_done')));
      await _settle(tester);
      // The order you tick them in is the order they play in.
      await tester.tap(find.byKey(const Key('pick_p2')));
      await tester.tap(find.byKey(const Key('pick_p1')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('playlist_pick_done')));
      await _settle(tester);
      expect(_body(server, 'POST', '/playlists'), {
        'name': 'Trips',
        'videoIds': ['p2', 'p1'],
      });
      expect(find.text('Trips · 2'), findsWidgets);
    });

    testWidgets('your own can be reordered, trimmed and deleted', (
      tester,
    ) async {
      final server = FakeFliqServer()..feedAuthor = 'alice';
      server.playlists['pl1'] = (name: 'Trips', videos: ['p1', 'p2', 'p3']);
      await _openScreen(
        tester,
        server,
        const PlaylistScreen(playlistId: 'pl1'),
      );
      expect(find.text('Trips'), findsOneWidget);
      final from = tester.getCenter(
        find.descendant(
          of: find.byKey(const Key('playlist_video_p1')),
          matching: find.byIcon(Icons.drag_handle_rounded),
        ),
      );
      final drag = await tester.startGesture(from);
      await tester.pump(const Duration(milliseconds: 200));
      for (var i = 0; i < 6; i++) {
        await drag.moveBy(const Offset(0, 35));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await drag.up();
      await _settle(tester);
      expect(server.playlists['pl1']!.videos, ['p2', 'p3', 'p1']);

      await tester.tap(find.byKey(const Key('playlist_remove_p3')));
      await _settle(tester);
      expect(server.playlists['pl1']!.videos, ['p2', 'p1']);

      await tester.tap(find.byKey(const Key('playlist_menu')));
      await _settle(tester);
      await tester.tap(find.text('Delete playlist'));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('playlist_delete_confirm')));
      await _settle(tester);
      expect(server.playlists, isEmpty);
    });

    testWidgets("someone else's can only be watched", (tester) async {
      final server = FakeFliqServer();
      server.playlists['pl1'] = (name: 'Trips', videos: ['p1', 'p2']);
      await _openScreen(
        tester,
        server,
        const PlaylistScreen(playlistId: 'pl1', playingId: 'p2'),
      );
      expect(find.text('Playing'), findsOneWidget);
      expect(find.byKey(const Key('playlist_menu')), findsNothing);
      expect(find.byIcon(Icons.drag_handle_rounded), findsNothing);
    });

    testWidgets('add a video from its menu', (tester) async {
      final server = FakeFliqServer()..feedAuthor = 'alice';
      server.playlists['pl1'] = (name: 'Trips', videos: []);
      await _openApp(tester, server);
      await _menu(tester, 'more_playlist');
      await tester.tap(find.byKey(const Key('add_playlist_pl1')));
      await _settle(tester);
      expect(server.playlists['pl1']!.videos, ['v1']);
      expect(find.text('Playlist · Trips'), findsOneWidget);
    });
  });

  group('your own posts', () {
    testWidgets('pin and delete', (tester) async {
      final server = FakeFliqServer()..feedAuthor = 'alice';
      await _openApp(tester, server);
      await _menu(tester, 'more_pin');
      expect(server.hits('POST', '/videos/v1/pin'), hasLength(1));
      expect(find.text('Pinned to your profile'), findsOneWidget);
      await _menu(tester, 'more_delete');
      expect(server.hits('DELETE', '/videos/v1'), isEmpty);
      await tester.tap(find.byKey(const Key('delete_post_confirm')));
      await _settle(tester);
      expect(server.hits('DELETE', '/videos/v1'), hasLength(1));
    });

    testWidgets("aren't offered on other people's videos", (tester) async {
      await _openApp(tester, FakeFliqServer());
      await tester.longPressAt(tester.getCenter(_playing()));
      await _settle(tester);
      expect(find.byKey(const Key('more_auto_scroll')), findsOneWidget);
      for (final k in ['more_pin', 'more_delete', 'more_playlist']) {
        expect(find.byKey(Key(k)), findsNothing);
      }
    });
  });

  group('scheduled posts', () {
    test('15 minutes to 30 days ahead', () {
      final now = DateTime(2026, 12, 26, 12);
      expect(scheduleProblem(DateTime(2026, 12, 26, 12, 5), now), isNotNull);
      expect(scheduleProblem(DateTime(2026, 12, 26, 12, 15), now), isNull);
      expect(scheduleProblem(DateTime(2027, 1, 20), now), isNull);
      expect(scheduleProblem(DateTime(2027, 2, 20), now), isNotNull);
    });

    test('the time is sent in UTC, and never with a draft', () {
      final at = DateTime(2027, 1, 2, 15);
      expect(
        PostOptions(scheduledFor: at).fields['scheduledFor'],
        at.toUtc().toIso8601String(),
      );
      expect(
        PostOptions(scheduledFor: at, draft: true).fields,
        isNot(contains('scheduledFor')),
      );
      expect(
        PostOptions(scheduledFor: at).copyWith(coverDataUrl: 'x').scheduledFor,
        at,
      );
    });

    testWidgets('pick a day and time on the post screen', (tester) async {
      tester.view.physicalSize = const Size(1170, 2532);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider(create: (_) => UploadsApi(_client(FakeFliqServer()))),
            ChangeNotifierProvider(create: (_) => PostQueue()),
          ],
          child: MaterialApp(
            theme: FliqTheme.dark(),
            home: const PostScreen.video(videoPath: '/tmp/x.mp4', seconds: 5),
          ),
        ),
      );
      final toggle = find.byKey(const Key('schedule_switch'));
      await tester.scrollUntilVisible(
        toggle,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Schedule'), findsNothing);
      await tester.tap(toggle);
      await _settle(tester);
      await tester.tap(find.byIcon(Icons.chevron_right).last);
      await _settle(tester);
      // Any day in the picker's last allowed month is far enough ahead.
      await tester.tap(find.text('1').last);
      await tester.tap(find.text('OK'));
      await _settle(tester);
      await tester.tap(find.text('OK'));
      await _settle(tester);
      expect(find.byKey(const Key('schedule_time')), findsOneWidget);
      expect(find.text('Schedule'), findsOneWidget);
      await tester.tap(find.descendant(of: toggle, matching: find.byType(Switch)));
      await _settle(tester);
      expect(find.byKey(const Key('schedule_time')), findsNothing);
    });

    testWidgets('list them, post one now, delete one', (tester) async {
      final server = FakeFliqServer();
      server.scheduledPosts.addAll({
        's1': '2027-01-02T09:00:00.000Z',
        's2': '2027-01-03T09:00:00.000Z',
      });
      await _openScreen(tester, server, const ScheduledPostsScreen());
      expect(find.byKey(const Key('scheduled_s1')), findsOneWidget);
      await tester.tap(find.byKey(const Key('scheduled_menu_s1')));
      await _settle(tester);
      await tester.tap(find.text('Post now'));
      await _settle(tester);
      expect(server.hits('POST', '/scheduled-posts/s1/publish'), hasLength(1));
      expect(find.byKey(const Key('scheduled_s1')), findsNothing);

      await tester.tap(find.byKey(const Key('scheduled_menu_s2')));
      await _settle(tester);
      await tester.tap(find.text('Delete'));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('scheduled_delete_confirm')));
      await _settle(tester);
      expect(find.text('Nothing scheduled'), findsOneWidget);
    });
  });
}
