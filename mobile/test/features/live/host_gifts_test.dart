import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/models/live.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/live/live_room_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/in_memory_token_storage.dart';

Future<void> _openRoom(
  WidgetTester tester,
  FakeFliqServer server, {
  required bool isHost,
}) async {
  final storage = InMemoryTokenStorage('tok-1');
  final client = ApiClient(
    baseUrl: 'http://test/api',
    tokenStorage: storage,
    client: server.client,
  );
  final room = LiveRoom.fromJson({
    'id': 'live1',
    'title': 'Morning chat',
    'giftsEnabled': true,
    'videoProvider': 'cloudflare', // no camera in widget tests
    'user': userJson(id: 'id-bob', username: 'bob'),
  });
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<FliqApi>(create: (_) => FliqApi(client)),
        ChangeNotifierProvider<AuthState>(
          create: (_) => AuthState(
            repository: AuthRepository(
              apiClient: client,
              tokenStorage: storage,
            ),
          ),
        ),
      ],
      child: MaterialApp(
        home: LiveRoomScreen(room: room, isHost: isHost),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
}

void _mayaSendsRose(FakeFliqServer server) {
  final maya = userJson(id: 'id-maya', username: 'maya');
  server.liveEvents.add({
    'id': 'e1',
    'type': 'gift',
    'userId': 'id-maya',
    'username': 'maya',
    'giftId': 'g1',
    'giftName': 'Rose',
    'giftEmoji': '🌹',
    'giftTier': 1,
    'quantity': 1,
    'giftCoins': 1500,
  });
  server.liveGiftSummary = {
    'coins': 1500,
    'diamonds': 750,
    'giftCount': 1,
    'topGifters': [
      {'user': maya, 'coins': 1500},
    ],
    'gifts': [
      {
        'id': 't1',
        'user': maya,
        'gift': {'name': 'Rose', 'emoji': '🌹'},
        'quantity': 1,
        'coins': 1500,
        'diamonds': 750,
        'createdAt': '2026-12-25T10:00:00Z',
      },
    ],
  };
}

void main() {
  testWidgets('the host sees who sent the first gift, and their total grows', (
    tester,
  ) async {
    final server = FakeFliqServer();
    await _openRoom(tester, server, isHost: true);
    final pill = find.byKey(const Key('host_gifts_pill'));
    expect(find.descendant(of: pill, matching: find.text('0')), findsOneWidget);

    // Nothing was said in the room before this gift.
    _mayaSendsRose(server);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 400));
    final lane = find.byKey(const Key('gift_lane'));
    expect(find.descendant(of: lane, matching: find.text('maya')), findsOne);
    expect(
      find.descendant(of: lane, matching: find.text('sent Rose')),
      findsOne,
    );
    expect(find.descendant(of: lane, matching: find.text('1,500')), findsOne);
    expect(find.descendant(of: pill, matching: find.text('1,500')), findsOne);

    await tester.tap(pill);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('You earned 750 diamonds from 1 gift'), findsOneWidget);
    expect(find.text('Top gifters'), findsOneWidget);
    expect(find.text('@maya'), findsNWidgets(2));

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the host total grows even if the gift message never arrives', (
    tester,
  ) async {
    final server = FakeFliqServer();
    await _openRoom(tester, server, isHost: true);
    _mayaSendsRose(server);
    server.liveEvents.clear();
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.descendant(
        of: find.byKey(const Key('host_gifts_pill')),
        matching: find.text('1,500'),
      ),
      findsOne,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('viewers see the gift but not the host total', (tester) async {
    final server = FakeFliqServer();
    await _openRoom(tester, server, isHost: false);
    _mayaSendsRose(server);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('gift_lane')), findsOneWidget);
    expect(find.byKey(const Key('host_gifts_pill')), findsNothing);
    expect(server.hits('GET', '/live/live1/gifts'), isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
