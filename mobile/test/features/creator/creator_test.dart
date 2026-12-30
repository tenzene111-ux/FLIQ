import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/creator/creator_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/in_memory_token_storage.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late FakeFliqServer server;

  Future<void> open(WidgetTester tester) async {
    server = FakeFliqServer();
    final storage = InMemoryTokenStorage('tok-1');
    final api = FliqApi(
      ApiClient(
        baseUrl: 'http://test/api',
        tokenStorage: storage,
        client: server.client,
      ),
    );
    await tester.pumpWidget(
      Provider<FliqApi>.value(
        value: api,
        child: const MaterialApp(home: CreatorScreen()),
      ),
    );
    await _settle(tester);
  }

  testWidgets('wallet shows coins, diamonds and gift history', (tester) async {
    await open(tester);
    expect(find.text('480'), findsOneWidget);
    expect(find.text('💎 50'), findsOneWidget);
    expect(find.text('🌹 Rose from @bob'), findsOneWidget);
    expect(find.text('+50 💎'), findsOneWidget);
  });

  testWidgets('earnings: join the creator program after confirming age', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Earnings'));
    await _settle(tester);
    expect(find.text('100+ followers'), findsOneWidget);
    expect(find.text('Nu. 50'), findsNWidgets(3));
    expect(find.text('- Nu. 35'), findsOneWidget);
    expect(find.text('Nu. 15'), findsOneWidget);
    await tester.tap(find.byKey(const Key('join_creator')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('confirm_adult')));
    await _settle(tester);
    expect(server.hits('POST', '/creator/monetization/join'), hasLength(1));
    expect(
      server.hits('POST', '/creator/monetization/join').first.body,
      contains('"confirmAdult":true'),
    );
    expect(find.byKey(const Key('cash_out')), findsOneWidget);
    expect(find.text('Set up cash out'), findsOneWidget);
  });

  testWidgets('analytics shows totals and switches range', (tester) async {
    await open(tester);
    await tester.tap(find.text('Analytics'));
    await _settle(tester);
    expect(find.text('900'), findsOneWidget);
    expect(find.text('120 (+5)'), findsOneWidget);
    expect(find.text('Views per day · 21 in this period'), findsOneWidget);
    await tester.tap(find.text('28 days'));
    await _settle(tester);
    expect(
      server
          .hits('GET', '/analytics/overview')
          .last
          .url
          .queryParameters['range'],
      '28',
    );
    expect(find.text('Views per day · 378 in this period'), findsOneWidget);
  });
}
