import 'dart:convert';

import 'package:fliq_mobile/core/data/fliq_api.dart';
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
}
