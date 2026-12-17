import 'dart:convert';

import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/sounds/sound_screen.dart';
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

Map<String, dynamic> _comment(
  String id,
  String text, {
  String user = 'bob',
  int replies = 0,
}) => {
  'id': id,
  'text': text,
  'user': userJson(id: 'id-$user', username: user),
  'createdAt': '2026-12-17T10:00:00Z',
  'likeCount': 0,
  'replyCount': replies,
};

Future<void> _openComments(WidgetTester tester) async {
  await tester.tap(find.bySemanticsLabel(RegExp(r'^Comments')).first);
  await _settle(tester);
}

void main() {
  testWidgets('view replies, then reply to a comment', (tester) async {
    final server = FakeFliqServer()
      ..comments = [_comment('c1', 'Do a part 2!', replies: 1)]
      ..replies = {
        'c1': [
          {..._comment('r1', 'Yes please', user: 'carol'), 'parentId': 'c1'},
        ],
      };
    await _open(tester, server);
    await _openComments(tester);

    await tester.tap(find.byKey(const Key('comment_replies_c1')));
    await _settle(tester);
    expect(find.text('Yes please'), findsOneWidget);

    // Reply to the reply: it goes under the top comment with an @mention.
    await tester.tap(find.byKey(const Key('comment_reply_r1')));
    await _settle(tester);
    expect(find.text('Replying to @carol'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('comment_input')), 'Agreed');
    await tester.tap(find.byKey(const Key('comment_send')));
    await _settle(tester);

    final post = server.requests.lastWhere(
      (r) => r.method == 'POST' && r.url.path.endsWith('/comments'),
    );
    final body = jsonDecode(post.body) as Map;
    expect(body['parentId'], 'c1');
    expect(body['text'], '@carol Agreed');
    expect(find.text('@carol Agreed'), findsOneWidget);
    expect(find.byKey(const Key('replying_to')), findsNothing);
  });

  testWidgets('you can delete your own comment', (tester) async {
    final server = FakeFliqServer()
      ..comments = [_comment('c5', 'My own words', user: 'alice')];
    await _open(tester, server);
    await _openComments(tester);

    await tester.longPress(find.byKey(const Key('comment_c5')));
    await _settle(tester);
    expect(find.byKey(const Key('comment_report')), findsNothing);
    await tester.tap(find.byKey(const Key('comment_delete')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('comment_delete_confirm')));
    await _settle(tester);
    expect(server.hits('DELETE', '/comments/c5'), hasLength(1));
    expect(find.text('My own words'), findsNothing);
  });

  testWidgets("someone else's comment can be reported, not deleted", (
    tester,
  ) async {
    final server = FakeFliqServer()..comments = [_comment('c1', 'Hi')];
    await _open(tester, server);
    await _openComments(tester);
    await tester.longPress(find.byKey(const Key('comment_c1')));
    await _settle(tester);
    expect(find.byKey(const Key('comment_report')), findsOneWidget);
    expect(find.byKey(const Key('comment_delete')), findsNothing);
  });

  testWidgets('the spinning disc opens the sound page', (tester) async {
    final server = FakeFliqServer();
    await _open(tester, server);
    final disc = find.byKey(const Key('rail_sound')).hitTestable().first;
    await tester.tap(disc);
    await _settle(tester);
    // The fake feed's videos have no sound id: a short note shows instead.
    expect(
      find.text('This video uses its original sound.').evaluate().isNotEmpty ||
          find.byType(SoundScreen).evaluate().isNotEmpty,
      isTrue,
    );
  });
}
