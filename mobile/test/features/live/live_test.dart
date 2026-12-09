import 'dart:convert';

import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/models/live.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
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

void main() {
  test(
    'a gift carries a one-time request id so retries are charged once',
    () async {
      final server = FakeFliqServer();
      final storage = InMemoryTokenStorage('tok-1');
      final api = FliqApi(
        ApiClient(
          baseUrl: 'http://test/api',
          tokenStorage: storage,
          client: server.client,
        ),
      );
      final id = FliqApi.newRequestId();
      expect(id, hasLength(32));
      expect(FliqApi.newRequestId(), isNot(id));

      await api.sendGift('live1', 'g1', id);
      final body = jsonDecode(
        server.hits('POST', '/live/live1/gifts').single.body,
      ) as Map;
      expect(body, {'giftId': 'g1', 'quantity': 1, 'requestId': id});
    },
  );

  testWidgets('the LIVE tab lists rooms that are on air', (tester) async {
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
    expect(server.hits('GET', '/api/live'), isEmpty); // not loaded until opened

    await tester.tap(find.byKey(const Key('live_tab')));
    await _settle(tester);
    expect(find.text('Morning chat'), findsOneWidget);
    expect(find.text('@bob'), findsWidgets);
    expect(find.text('1.5K'), findsOneWidget);
    expect(find.byKey(const Key('go_live_button')), findsOneWidget);
  });

  test('stage state reads seats, requests and my own status', () {
    final stage = StageState.fromJson({
      'status': 'live',
      'roomType': 'audio',
      'hostUid': 11,
      'maxGuests': 8,
      'viewerCount': 40,
      'seats': [
        {
          'user': {'id': 'u2', 'username': 'cara', 'displayName': 'Cara'},
          'uid': 22,
          'mutedByHost': true,
        },
      ],
      'requests': [
        {
          'user': {'id': 'u3', 'username': 'dan', 'displayName': 'Dan'},
        },
      ],
      'myStatus': 'requested',
      'myMutedByHost': false,
    });
    expect(stage.seats.single.user.username, 'cara');
    expect(stage.seats.single.uid, 22);
    expect(stage.seats.single.mutedByHost, isTrue);
    expect(stage.requests.single.username, 'dan');
    expect(stage.myStatus, 'requested');
    expect(stage.maxGuests, 8);
  });

  testWidgets('going LIVE offers a video or an audio room', (tester) async {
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
    await tester.tap(find.byKey(const Key('live_tab')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('go_live_button')));
    await _settle(tester);
    expect(find.text('Audio room'), findsOneWidget);
    expect(find.text('Let viewers ask to join (up to 3)'), findsOneWidget);
    await tester.tap(find.text('Audio room'));
    await _settle(tester);
    expect(find.text('Let listeners ask for a seat (up to 8)'), findsOneWidget);
  });
}
