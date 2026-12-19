import 'dart:convert';

import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/feed/share_sheet.dart';
import 'package:fliq_mobile/features/feed/video_page.dart';
import 'package:fliq_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/fake_video_player.dart';
import '../../helpers/in_memory_token_storage.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<FakeFliqServer> _open(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final server = FakeFliqServer();
  final storage = InMemoryTokenStorage('tok-1');
  await tester.pumpWidget(
    FliqApp(
      tokenStorage: storage,
      apiClient: ApiClient(
        baseUrl: 'http://test/api',
        tokenStorage: storage,
        client: server.client,
      ),
    ),
  );
  await _settle(tester);
  return server;
}

Future<void> _openShare(WidgetTester tester) async {
  await tester.tap(find.bySemanticsLabel(RegExp(r'^Share')).first);
  await _settle(tester);
}

Future<void> _longPress(WidgetTester tester) async {
  await tester.longPressAt(
    tester.getCenter(find.byType(VideoPage).hitTestable().first),
  );
  await _settle(tester);
}

void main() {
  late List<Uri> opened;
  late List<String> shared;
  late bool appsInstalled;

  setUp(() {
    FakeVideoPlayer.install();
    feedClean.value = false;
    opened = [];
    shared = [];
    appsInstalled = true;
    openShareApp = (uri) async {
      opened.add(uri);
      return appsInstalled;
    };
    systemShare = (text) async => shared.add(text);
  });

  testWidgets('send a video to a FLIQ chat', (tester) async {
    final server = await _open(tester);
    await _openShare(tester);
    expect(find.text('Send to'), findsOneWidget);
    await tester.tap(find.byKey(const Key('share_friend_bob')));
    await _settle(tester);
    final send = server.requests.lastWhere(
      (r) => r.url.path.endsWith('/messages/share'),
    );
    final body = jsonDecode(send.body) as Map;
    expect(body['kind'], 'video');
    expect(body['toUsernames'], ['bob']);
    expect(find.text('Sent'), findsOneWidget);
  });

  testWidgets('WhatsApp opens with the video link', (tester) async {
    final server = await _open(tester);
    await _openShare(tester);
    await tester.tap(find.byKey(const Key('share_whatsapp')));
    await _settle(tester);
    expect(opened.single.scheme, 'whatsapp');
    expect(Uri.decodeComponent(opened.single.query), contains('/video/'));
    expect(server.hits('POST', RegExp(r'/videos/\w+/share$')).length, 1);
  });

  testWidgets('Messenger not installed falls back to the phone share menu', (
    tester,
  ) async {
    appsInstalled = false;
    await _open(tester);
    await _openShare(tester);
    await tester.tap(find.byKey(const Key('share_messenger')));
    await _settle(tester);
    expect(opened.single.scheme, 'fb-messenger');
    expect(shared.single, contains('/video/'));
  });

  testWidgets('copy link puts the link on the clipboard', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await _open(tester);
    await _openShare(tester);
    await tester.tap(find.byKey(const Key('share_copy')));
    await _settle(tester);
    expect(copied, contains('/video/'));
    expect(find.text('Link copied'), findsOneWidget);
  });

  testWidgets('QR code, More and Repost are in the share panel', (
    tester,
  ) async {
    final server = await _open(tester);
    await _openShare(tester);
    await tester.tap(find.byKey(const Key('share_qr')));
    await _settle(tester);
    expect(find.byKey(const Key('share_qr_code')), findsOneWidget);
    await tester.tap(find.text('Done'));
    await _settle(tester);

    await _openShare(tester);
    await tester.tap(find.byKey(const Key('share_more')));
    await _settle(tester);
    expect(shared, hasLength(1));

    await _openShare(tester);
    await tester.tap(find.byKey(const Key('share_repost')));
    await _settle(tester);
    expect(server.hits('POST', RegExp(r'/videos/\w+/repost$')).length, 1);
  });

  testWidgets('clear display hides the buttons until you tap', (tester) async {
    await _open(tester);
    expect(find.byKey(const Key('feed_search')).hitTestable(), findsOneWidget);
    await _longPress(tester);
    await tester.tap(find.byKey(const Key('more_clear_display')));
    await _settle(tester);
    expect(feedClean.value, isTrue);
    expect(find.byKey(const Key('feed_search')).hitTestable(), findsNothing);
    expect(find.byKey(const Key('rail_sound')).hitTestable(), findsNothing);
    await tester.tapAt(
      tester.getCenter(find.byType(VideoPage).hitTestable().first),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await _settle(tester);
    expect(feedClean.value, isFalse);
    expect(find.byKey(const Key('feed_search')).hitTestable(), findsOneWidget);
  });

  testWidgets('long press adds the video to Favorites', (tester) async {
    final server = await _open(tester);
    await _longPress(tester);
    expect(find.text('Not interested'), findsOneWidget);
    expect(find.byKey(const Key('more_report')), findsOneWidget);
    await tester.tap(find.byKey(const Key('more_favorite')));
    await _settle(tester);
    expect(server.hits('POST', RegExp(r'/videos/\w+/save$')).length, 1);
  });
}
