import 'dart:async';
import 'dart:io';

import 'package:fliq_mobile/core/links/deep_links.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/create/media_tools.dart';
import 'package:fliq_mobile/features/feed/save_video.dart';
import 'package:fliq_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_media_tools.dart';
import '../../helpers/fake_server.dart';
import '../../helpers/in_memory_token_storage.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

class _FakeLinks implements DeepLinks {
  final controller = StreamController<Uri>.broadcast();
  Uri? first;
  @override
  Future<Uri?> initial() async => first;
  @override
  Stream<Uri> get links => controller.stream;
}

class _FakeGallery implements GallerySaver {
  _FakeGallery({this.allowed = true});
  final bool allowed;
  final saved = <String>[];
  @override
  Future<bool> askAccess() async => allowed;
  @override
  Future<void> saveVideo(String path) async => saved.add(path);
}

Future<FakeFliqServer> _pumpApp(
  WidgetTester tester, {
  FakeFliqServer? server,
  DeepLinks? links,
}) async {
  final s = server ?? FakeFliqServer();
  final storage = InMemoryTokenStorage('tok-1');
  await tester.pumpWidget(
    FliqApp(
      tokenStorage: storage,
      deepLinks: links,
      apiClient: ApiClient(
        baseUrl: 'http://test/api',
        tokenStorage: storage,
        client: s.client,
      ),
    ),
  );
  await _settle(tester);
  return s;
}

void main() {
  group('FLIQ links', () {
    test('videos and profiles are recognised', () {
      final v = parseFliqLink(Uri.parse('https://fliqapp.app/video/abc123'));
      expect(v, isA<VideoLink>());
      expect((v as VideoLink).videoId, 'abc123');
      final p = parseFliqLink(
        Uri.parse('https://fliq-beta.vercel.app/profile/tenzin'),
      );
      expect((p as ProfileLink).username, 'tenzin');
      expect(
        (parseFliqLink(
          Uri.parse('https://fliqapp.app/@bob'),
        ) as ProfileLink).username,
        'bob',
      );
    });

    test('other sites and pages are ignored', () {
      expect(parseFliqLink(Uri.parse('https://evil.com/video/abc')), isNull);
      expect(parseFliqLink(Uri.parse('https://fliqapp.app/settings')), isNull);
      expect(parseFliqLink(Uri.parse('https://fliqapp.app/video/')), isNull);
      expect(parseFliqLink(Uri.parse('fliq://auth?code=1')), isNull);
    });

    testWidgets('a shared video link opens that video in the app', (
      tester,
    ) async {
      final links = _FakeLinks();
      final server = await _pumpApp(tester, links: links);
      links.controller.add(Uri.parse('https://fliqapp.app/video/v2'));
      await _settle(tester);
      expect(server.hits('GET', '/videos/v2'), hasLength(1));
      expect(find.byType(BackButton), findsOneWidget);

      links.controller.add(Uri.parse('https://fliqapp.app/profile/carol'));
      await _settle(tester);
      expect(server.hits('GET', '/users/carol'), isNotEmpty);
    });
  });

  group('save video', () {
    test('the watermark switches corners and keeps the sound', () {
      final args = watermarkArgs('in.mp4', 'wm.png', 'out.mp4');
      final filter = args[args.indexOf('-filter_complex') + 1];
      expect(filter, contains('overlay='));
      expect(filter, contains('mod(t\\,8)'));
      expect(args, containsAllInOrder(['-map', '[v]', '-map', '0:a?']));
      expect(args.last, 'out.mp4');
    });

    testWidgets('downloads, stamps and saves to the gallery', (tester) async {
      final tools = FakeMediaTools();
      final gallery = _FakeGallery();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<MediaTools>.value(value: tools),
            Provider<GallerySaver>.value(value: gallery),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (c) => TextButton(
                  onPressed: () => saveVideoToPhone(
                    c,
                    videoUrl: 'https://cdn/v1.mp4',
                    username: 'bob',
                    makeWatermark: (_) async => [1, 2, 3],
                  ),
                  child: const Text('save'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(() async {
        await tester.tap(find.text('save'));
        await Future<void>.delayed(const Duration(milliseconds: 500));
      });
      await tester.pump();
      expect(tools.downloads, ['https://cdn/v1.mp4']);
      expect(tools.runs.single, contains('-filter_complex'));
      expect(gallery.saved, hasLength(1));
      expect(File(gallery.saved.single).existsSync(), isTrue);
      expect(find.text('Saved to your gallery.'), findsOneWidget);
    });

    testWidgets('nothing is downloaded without gallery access', (tester) async {
      final tools = FakeMediaTools();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<MediaTools>.value(value: tools),
            Provider<GallerySaver>.value(value: _FakeGallery(allowed: false)),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (c) => TextButton(
                  onPressed: () => saveVideoToPhone(
                    c,
                    videoUrl: 'https://cdn/v1.mp4',
                    username: 'bob',
                  ),
                  child: const Text('save'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('save'));
      await tester.pump();
      expect(tools.downloads, isEmpty);
      expect(find.textContaining('Allow FLIQ'), findsOneWidget);
    });
  });

  group('comments', () {
    Map<String, dynamic> bobComment() => {
      'id': 'c1',
      'text': 'Do a part 2!',
      'user': userJson(id: 'id-bob', username: 'bob'),
      'createdAt': '2026-12-17T10:00:00Z',
      'likeCount': 3,
      'isLiked': false,
      'isPinned': false,
    };

    testWidgets('liking a comment, then unliking it', (tester) async {
      final server = FakeFliqServer()..comments = [bobComment()];
      await _pumpApp(tester, server: server);
      await tester.tap(find.bySemanticsLabel(RegExp(r'^Comments')).first);
      await _settle(tester);
      expect(find.text('Do a part 2!'), findsOneWidget);
      await tester.tap(find.byKey(const Key('comment_like_c1')));
      await _settle(tester);
      expect(server.hits('POST', '/comments/c1/like'), hasLength(1));
      final like = find.byKey(const Key('comment_like_c1'));
      expect(find.descendant(of: like, matching: find.text('4')), findsOne);
      await tester.tap(like);
      await _settle(tester);
      expect(server.hits('DELETE', '/comments/c1/like'), hasLength(1));
      expect(find.descendant(of: like, matching: find.text('3')), findsOne);
    });

    testWidgets('the creator can pin a comment and reply with a video', (
      tester,
    ) async {
      final server = FakeFliqServer()
        ..feedAuthor = 'alice'
        ..comments = [bobComment()];
      await _pumpApp(tester, server: server);
      await tester.tap(find.bySemanticsLabel(RegExp(r'^Comments')).first);
      await _settle(tester);
      await tester.longPress(find.byKey(const Key('comment_c1')));
      await _settle(tester);
      expect(find.byKey(const Key('comment_reply_video')), findsOneWidget);
      // Someone else's comment can still be reported.
      expect(find.byKey(const Key('comment_report')), findsOneWidget);
      await tester.tap(find.byKey(const Key('comment_pin')));
      await _settle(tester);
      expect(server.hits('POST', '/comments/c1/pin'), hasLength(1));
      expect(find.byKey(const Key('comment_pinned_c1')), findsOneWidget);
    });

    testWidgets("viewers don't get creator options", (tester) async {
      final server = FakeFliqServer()..comments = [bobComment()];
      await _pumpApp(tester, server: server);
      await tester.tap(find.bySemanticsLabel(RegExp(r'^Comments')).first);
      await _settle(tester);
      await tester.longPress(find.byKey(const Key('comment_c1')));
      await _settle(tester);
      expect(find.byKey(const Key('comment_pin')), findsNothing);
      expect(find.byKey(const Key('comment_reply_video')), findsNothing);
      expect(find.byKey(const Key('comment_report')), findsOneWidget);
    });
  });

  testWidgets('Friends tab asks for mutual follows and suggests accounts', (
    tester,
  ) async {
    final server = await _pumpApp(tester);
    await tester.tap(find.byKey(const Key('tab_friends')));
    await _settle(tester);
    expect(
      server.hits('GET', '/videos/feed').last.url.queryParameters['tab'],
      'friends',
    );
    expect(find.byKey(const Key('suggested_accounts')), findsOneWidget);
    await tester.tap(find.byKey(const Key('suggest_follow_carol')));
    await _settle(tester);
    expect(server.hits('POST', '/users/carol/follow'), hasLength(1));
    expect(find.text('Following'), findsWidgets);
  });

  testWidgets('the video menu offers Save video', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.bySemanticsLabel(RegExp(r'^More')).first);
    await _settle(tester);
    expect(find.byKey(const Key('more_save_video')), findsOneWidget);
  });
}
