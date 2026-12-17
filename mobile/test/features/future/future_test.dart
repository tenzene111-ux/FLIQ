import 'dart:convert';

import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/models/capsule.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/future/capsule_screen.dart';
import 'package:fliq_mobile/features/future/future_screen.dart';
import 'package:fliq_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/fake_video_player.dart';
import '../../helpers/in_memory_token_storage.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Widget _screen(FakeFliqServer server, Widget home) {
  final storage = InMemoryTokenStorage('tok-1');
  final api = ApiClient(
    baseUrl: 'http://test/api',
    tokenStorage: storage,
    client: server.client,
  );
  return Provider<FliqApi>.value(
    value: FliqApi(api),
    child: MaterialApp(home: home),
  );
}

Map<String, dynamic> _capsule({
  required String id,
  required bool locked,
  String? note,
  String? mediaUrl,
  bool isMine = false,
}) => {
  'id': id,
  'title': 'For 2030',
  'audience': 'people',
  'unlockAt': locked
      ? DateTime.now().add(const Duration(days: 400)).toUtc().toIso8601String()
      : '2026-12-01T09:00:00Z',
  'createdAt': '2025-12-01T09:00:00Z',
  'locked': locked,
  'isMine': isMine,
  'recipientCount': 1,
  'hasMedia': mediaUrl != null || locked,
  'owner': userJson(id: 'id-bob', username: 'bob'),
  'note': note,
  'mediaUrl': mediaUrl,
  'mediaType': mediaUrl == null ? null : 'image',
};

void main() {
  setUp(() {
    FakeVideoPlayer.install();
  });

  testWidgets('seal a capsule with a note, a photo and a friend', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final server = FakeFliqServer();
    await tester.pumpWidget(
      _screen(
        server,
        FutureScreen(
          pickMedia: () async => UploadFile(
            name: 'beach.jpg',
            contentType: 'image/jpeg',
            length: 4,
            open: () => Stream.value([1, 2, 3, 4]),
          ),
        ),
      ),
    );
    await _settle(tester);
    expect(find.text('No capsules yet'), findsOneWidget);

    await tester.tap(find.byKey(const Key('future_new')));
    await _settle(tester);
    await tester.enterText(
      find.byKey(const Key('capsule_title')),
      'Open on graduation day',
    );
    await tester.enterText(
      find.byKey(const Key('capsule_note_field')),
      'We did it!',
    );
    await tester.tap(find.byKey(const Key('capsule_attach')));
    await _settle(tester);
    expect(find.text('Photo added · change'), findsOneWidget);
    await tester.tap(find.byKey(const Key('unlock_5y')));
    await tester.tap(find.byKey(const Key('audience_people')));
    await _settle(tester);
    await tester.enterText(find.byKey(const Key('capsule_person')), '@bob');
    await tester.tap(find.byKey(const Key('capsule_person_add')));
    await _settle(tester);
    expect(find.text('@bob'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('capsule_seal')));
    await tester.tap(find.byKey(const Key('capsule_seal')));
    await _settle(tester);

    final upload = server.requests.firstWhere(
      (r) => r.url.path.endsWith('/uploads/direct'),
    );
    expect((jsonDecode(upload.body) as Map)['kind'], 'capsule');
    expect(server.hits('PUT', '/put/capsule'), hasLength(1));
    final made =
        jsonDecode(server.hits('POST', '/capsules').single.body) as Map;
    expect(made['title'], 'Open on graduation day');
    expect(made['note'], 'We did it!');
    expect(made['mediaUrl'], 'https://media.test/capsules/u1/1.jpg');
    expect(made['mediaType'], 'image');
    expect(made['audience'], 'people');
    expect(made['recipients'], ['bob']);
    final unlock = DateTime.parse(made['unlockAt'] as String);
    expect(unlock.difference(DateTime.now()).inDays, greaterThan(365 * 4));

    // Back on the list, sealed.
    expect(find.text('Open on graduation day'), findsOneWidget);
    expect(find.textContaining('Opens in 5 years'), findsOneWidget);
  });

  testWidgets('a capsule needs a name and something inside', (tester) async {
    final server = FakeFliqServer();
    await tester.pumpWidget(_screen(server, const FutureScreen()));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('future_new')));
    await _settle(tester);
    await tester.ensureVisible(find.byKey(const Key('capsule_seal')));
    await tester.tap(find.byKey(const Key('capsule_seal')));
    await _settle(tester);
    expect(find.text('Give your capsule a name.'), findsOneWidget);
    expect(server.hits('POST', '/capsules'), isEmpty);
  });

  testWidgets('a sealed capsule counts down and hides what is inside', (
    tester,
  ) async {
    final server = FakeFliqServer()
      ..capsules.add(_capsule(id: 'cap1', locked: true));
    await tester.pumpWidget(
      _screen(server, const CapsuleScreen(capsuleId: 'cap1')),
    );
    await _settle(tester);
    expect(find.byKey(const Key('capsule_countdown')), findsOneWidget);
    expect(find.text('1 year'), findsOneWidget);
    expect(find.byKey(const Key('capsule_note')), findsNothing);
    expect(find.textContaining('not even its maker'), findsOneWidget);
    await tester.pumpWidget(const SizedBox()); // stops the countdown timer
  });

  testWidgets('an open capsule shows its note and photo', (tester) async {
    final server = FakeFliqServer()
      ..capsules.add(
        _capsule(
          id: 'cap2',
          locked: false,
          note: 'Hello from 2026',
          mediaUrl: 'https://media.test/capsules/u1/1.jpg',
        ),
      );
    await tester.pumpWidget(
      _screen(server, const CapsuleScreen(capsuleId: 'cap2')),
    );
    await _settle(tester);
    expect(find.text('Hello from 2026'), findsOneWidget);
    expect(find.byKey(const Key('capsule_image')), findsOneWidget);
    expect(find.text('From @bob'), findsOneWidget);
    expect(find.byKey(const Key('capsule_delete')), findsNothing);
  });

  testWidgets('the owner can delete a capsule', (tester) async {
    final server = FakeFliqServer()
      ..capsules.add(_capsule(id: 'cap3', locked: true, isMine: true));
    await tester.pumpWidget(_screen(server, const FutureScreen()));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('capsule_cap3')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('capsule_delete')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('capsule_delete_confirm')));
    await _settle(tester);
    expect(server.hits('DELETE', '/capsules/cap3'), hasLength(1));
    expect(find.text('No capsules yet'), findsOneWidget);
  });

  testWidgets('an opened-capsule notification opens the capsule', (
    tester,
  ) async {
    final server = FakeFliqServer()
      ..capsuleNotification = true
      ..capsules.add(
        _capsule(id: 'cap-open', locked: false, note: 'Surprise!'),
      );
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
    await tester.tap(find.byKey(const Key('inbox_tab')));
    await _settle(tester);
    await tester.tap(find.text('Activity'));
    await _settle(tester);
    expect(
      find.text('Bob opened a time capsule for you: For 2030'),
      findsOneWidget,
    );
    await tester.tap(find.text('Bob opened a time capsule for you: For 2030'));
    await _settle(tester);
    expect(find.text('Surprise!'), findsOneWidget);
  });

  test('time left reads naturally', () {
    final now = DateTime(2026, 1, 1);
    expect(timeUntil(DateTime(2031, 1, 2), now: now), '5 years');
    expect(timeUntil(DateTime(2026, 4, 15), now: now), '3 months');
    expect(timeUntil(DateTime(2026, 1, 4), now: now), '3 days');
    expect(timeUntil(DateTime(2026, 1, 1, 2, 5), now: now), '2 h 5 min');
    expect(CapsuleAudience.from('public'), CapsuleAudience.everyone);
  });
}
