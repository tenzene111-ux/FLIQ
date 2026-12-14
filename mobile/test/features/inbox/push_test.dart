import 'dart:async';
import 'dart:convert';

import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/core/push/push_messaging.dart';
import 'package:fliq_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/in_memory_token_storage.dart';

class FakePush implements PushMessaging {
  final tapsCtl = StreamController<PushTap>.broadcast();
  final refreshCtl = StreamController<String>.broadcast();

  @override
  String get platform => 'android';
  @override
  Future<String?> start() async => 'push-token-1';
  @override
  Stream<PushTap> get taps => tapsCtl.stream;
  @override
  Stream<String> get tokenRefresh => refreshCtl.stream;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets(
    'registers for pushes, opens a tapped chat, and stops on sign-out',
    (tester) async {
      final server = FakeFliqServer();
      final storage = InMemoryTokenStorage('tok-1');
      final push = FakePush();
      await tester.pumpWidget(
        FliqApp(
          tokenStorage: storage,
          push: push,
          apiClient: ApiClient(
            baseUrl: 'http://test/api',
            tokenStorage: storage,
            client: server.client,
          ),
        ),
      );
      await _settle(tester);

      final registered = server.hits('POST', '/push/devices');
      expect(registered, hasLength(1));
      expect(jsonDecode(registered.first.body), {
        'token': 'push-token-1',
        'platform': 'android',
      });

      push.tapsCtl.add(
        const PushTap({
          'kind': 'message',
          'conversationId': 'conv1',
        }, title: 'Bob'),
      );
      await _settle(tester);
      expect(find.text('Hey Alice!'), findsOneWidget);
      await tester.pageBack();
      await _settle(tester);

      await tester.tap(find.byKey(const Key('profile_tab')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('settings_button')));
      await _settle(tester);
      await tester.scrollUntilVisible(
        find.byKey(const Key('settings_sign_out')),
        300,
        scrollable: find.descendant(
          of: find.byKey(const Key('settings_list')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.ensureVisible(find.byKey(const Key('settings_sign_out')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_sign_out')));
      await _settle(tester);
      final removed = server.hits('DELETE', '/push/devices');
      expect(removed, hasLength(1));
      expect(jsonDecode(removed.first.body), {'token': 'push-token-1'});
      expect(removed.first.headers['Authorization'], 'Bearer tok-1');
      expect(await storage.readToken(), isNull);
    },
  );
}
