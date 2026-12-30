import 'package:flutter/rendering.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/discover/video_list_screen.dart';
import 'package:fliq_mobile/features/profile/profile_screen.dart';
import 'package:fliq_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/in_memory_token_storage.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _open(WidgetTester tester, FakeFliqServer server) async {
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
}

/// Taps the first occurrence of [word] inside the on-screen caption.
Future<void> _tapWord(WidgetTester tester, String word) async {
  final caption = find.byKey(const Key('caption_text')).hitTestable().first;
  final text = tester.widget<Text>(caption).textSpan!.toPlainText();
  final box = tester.renderObject<RenderParagraph>(
    find.descendant(of: caption, matching: find.byType(RichText)).first,
  );
  final i = text.indexOf(word);
  final boxes = box.getBoxesForSelection(
    TextSelection(baseOffset: i, extentOffset: i + word.length),
  );
  final local = boxes.first.toRect().center;
  await tester.tapAt(box.localToGlobal(local));
  await _settle(tester);
}

void main() {
  testWidgets('tapping a #hashtag opens its videos', (tester) async {
    final server = FakeFliqServer()..feedCaption = 'Sunset walk #paro';
    await _open(tester, server);
    await _tapWord(tester, '#paro');
    expect(find.byType(VideoListScreen), findsOneWidget);
    expect(find.text('#paro'), findsWidgets);
    expect(server.hits('GET', '/hashtags/paro'), isNotEmpty);
  });

  testWidgets('tapping an @mention opens that profile', (tester) async {
    final server = FakeFliqServer()..feedCaption = 'With @carol today.';
    await _open(tester, server);
    await _tapWord(tester, '@carol');
    expect(find.byType(ProfileScreen), findsOneWidget);
    expect(server.hits('GET', '/users/carol'), isNotEmpty);
  });

  testWidgets('long captions fold with more / less', (tester) async {
    final server = FakeFliqServer()
      ..feedCaption = List.filled(40, 'word').join(' ');
    await _open(tester, server);
    final more = find.byKey(const Key('caption_more')).hitTestable().first;
    expect(find.descendant(of: more, matching: find.text('more')), findsOne);
    await tester.tap(more);
    await _settle(tester);
    expect(find.text('less'), findsWidgets);
  });

  testWidgets('the place tag opens videos from that place', (tester) async {
    final server = FakeFliqServer()..feedLocation = 'Thimphu';
    await _open(tester, server);
    await tester.tap(
      find.byKey(const Key('caption_location')).hitTestable().first,
    );
    await _settle(tester);
    expect(find.byType(VideoListScreen), findsOneWidget);
    final hit = server.requests.lastWhere(
      (r) => r.url.path.endsWith('/locations'),
    );
    expect(hit.url.queryParameters['name'], 'Thimphu');
  });
}
