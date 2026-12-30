import 'dart:convert';

import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/core/ui/safety.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import '../helpers/in_memory_token_storage.dart';

void main() {
  late List<http.Request> requests;
  late FliqApi api;

  setUp(() {
    requests = [];
    final client = MockClient((r) async {
      requests.add(r);
      return http.Response(
        jsonEncode({'ok': true}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final storage = InMemoryTokenStorage();
    api = FliqApi(
      ApiClient(
        baseUrl: 'http://test/api',
        tokenStorage: storage,
        client: client,
      ),
    );
  });

  Widget host(void Function(BuildContext) onTap) => Provider<FliqApi>.value(
    value: api,
    child: MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (c) => Center(
            child: TextButton(
              onPressed: () => onTap(c),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('reporting a video sends the reason to the moderators', (
    tester,
  ) async {
    await tester.pumpWidget(
      host((c) => showReportSheet(c, targetType: 'video', targetId: 'v1')),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.text('Bullying or harassment'), findsOneWidget);

    await tester.tap(find.byKey(const Key('report_reason_harassment')));
    await tester.pumpAndSettle();

    final r = requests.single;
    expect(r.method, 'POST');
    expect(r.url.path, '/api/reports');
    expect(jsonDecode(r.body), {
      'targetType': 'video',
      'targetId': 'v1',
      'reason': 'harassment',
    });
    expect(find.byKey(const Key('report_sent')), findsOneWidget);
  });

  testWidgets('closing the report sheet sends nothing', (tester) async {
    await tester.pumpWidget(
      host((c) => showReportSheet(c, targetType: 'user', targetId: 'u2')),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
  });

  testWidgets('blocking asks first, then blocks', (tester) async {
    var blocked = false;
    await tester.pumpWidget(
      host(
        (c) => showUserSafetySheet(
          c,
          userId: 'id-bob',
          username: 'bob',
          onBlocked: () => blocked = true,
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('user_block')));
    await tester.pumpAndSettle();
    expect(find.text('Block @bob?'), findsOneWidget);
    expect(requests, isEmpty);

    await tester.tap(find.byKey(const Key('block_confirm')));
    await tester.pumpAndSettle();
    expect(requests.single.method, 'POST');
    expect(requests.single.url.path, '/api/users/bob/block');
    expect(blocked, isTrue);
  });

  testWidgets('reporting a person sends their id', (tester) async {
    await tester.pumpWidget(
      host((c) => showUserSafetySheet(c, userId: 'id-bob', username: 'bob')),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('user_report')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('report_reason_spam')));
    await tester.pumpAndSettle();
    expect(jsonDecode(requests.single.body), {
      'targetType': 'user',
      'targetId': 'id-bob',
      'reason': 'spam',
    });
  });
}
