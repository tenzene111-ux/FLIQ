import 'package:fliq_mobile/core/auth/supabase_session.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/models/inbox.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/core/realtime/live_updates.dart';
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

/// Stands in for Supabase Realtime: tests push signals by hand.
class FakeConnector implements RealtimeConnector {
  void Function(LiveSignal)? push;
  String? topic;
  bool stopped = false;

  @override
  Future<Future<void> Function()> connect({
    required String url,
    required String key,
    required String topic,
    required String accessToken,
    required Future<String?> Function() renewToken,
    required void Function(LiveSignal signal) onSignal,
    required void Function(bool live) onLive,
  }) async {
    this.topic = topic;
    push = onSignal;
    onLive(true);
    return () async => stopped = true;
  }
}

Widget _app(FakeFliqServer server, InMemoryTokenStorage storage) => FliqApp(
  tokenStorage: storage,
  apiClient: ApiClient(
    baseUrl: 'http://test/api',
    tokenStorage: storage,
    client: server.client,
  ),
);

void main() {
  test('notification sentences match the website', () {
    final n = FliqNotification.fromJson({
      'id': 'x',
      'type': 'like',
      'isRead': false,
      'createdAt': '2026-12-12T09:00:00Z',
      'actor': userJson(username: 'alex'),
      'secondActor': userJson(id: 'u2', username: 'maya'),
      'othersCount': 3,
    });
    expect(n.sentence, 'Alex, Maya and 3 others liked your video.');
  });

  testWidgets('inbox shows badges, chats and activity; sending a message', (
    tester,
  ) async {
    final server = FakeFliqServer();
    final storage = InMemoryTokenStorage('tok-1');
    await tester.pumpWidget(_app(server, storage));
    await _settle(tester);

    // Like the website: unread chats on Inbox, notifications on the bell.
    expect(
      find.descendant(
        of: find.byKey(const Key('inbox_tab')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('feed_bell')),
        matching: find.text('2'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('inbox_tab')));
    await _settle(tester);
    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('Hey Alice!'), findsOneWidget);

    await tester.tap(find.byKey(const Key('chat_conv1')));
    await _settle(tester);
    expect(find.text('Hey Alice!'), findsOneWidget);
    expect(server.hits('POST', '/conversations/conv1/read'), hasLength(1));
    await tester.enterText(find.byKey(const Key('chat_input')), 'Hi Bob');
    await tester.pump();
    await tester.tap(find.byKey(const Key('chat_send')));
    await _settle(tester);
    expect(find.text('Hi Bob'), findsOneWidget);
    expect(server.hits('POST', '/conversations/conv1/messages'), hasLength(1));
    await tester.pageBack();
    await _settle(tester);

    // Activity tab marks notifications read.
    await tester.tap(find.text('Activity'));
    await _settle(tester);
    expect(find.text('Bob started following you.'), findsOneWidget);
    expect(server.hits('POST', '/notifications/read-all'), hasLength(1));
  });

  testWidgets('the bell on the feed opens Activity', (tester) async {
    final server = FakeFliqServer();
    final storage = InMemoryTokenStorage('tok-1');
    await tester.pumpWidget(_app(server, storage));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('feed_bell')));
    await _settle(tester);
    expect(find.text('Bob started following you.'), findsOneWidget);
    expect(server.hits('POST', '/notifications/read-all'), isNotEmpty);
  });

  testWidgets('Message button on a profile opens the chat', (tester) async {
    final server = FakeFliqServer();
    final storage = InMemoryTokenStorage('tok-1');
    await tester.pumpWidget(_app(server, storage));
    await _settle(tester);
    await tester.tap(find.text('@bob'));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('message_button')));
    await _settle(tester);
    expect(server.hits('POST', '/conversations/with/bob'), hasLength(1));
    expect(find.text('Hey Alice!'), findsOneWidget);
  });

  test('live signals reach screens and refresh the badges', () async {
    final server = FakeFliqServer()..realtimeEnabled = true;
    // Realtime on, and this sign-in has a Supabase session.
    final storage = InMemoryTokenStorage(
      'tok-1',
      SupabaseSession(
        accessToken: 'tok-1',
        refreshToken: 'r',
        expiresAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      ),
    );
    final client = ApiClient(
      baseUrl: 'http://test/api',
      tokenStorage: storage,
      client: server.client,
    );
    final connector = FakeConnector();
    final live = LiveUpdates(
      api: FliqApi(client),
      client: client,
      connector: connector,
    );
    await live.start();
    expect(connector.topic, 'user:abc');
    expect(live.live, isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(live.counts.total, 3);

    final got = <LiveSignal>[];
    final sub = live.signals.listen(got.add);
    server.unreadNotifications = 5;
    connector.push!(const LiveSignal('notification', {'id': 'n2'}));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(got.single.event, 'notification');
    expect(live.counts.notifications, 5);

    await sub.cancel();
    live.dispose();
    expect(connector.stopped, isTrue);
  });
}
