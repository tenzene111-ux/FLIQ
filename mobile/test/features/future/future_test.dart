import 'dart:convert';

import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/models/capsule.dart';
import 'package:fliq_mobile/core/models/inbox.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/future/capsule_media.dart';
import 'package:fliq_mobile/features/future/capsule_screen.dart';
import 'package:fliq_mobile/features/future/future_screen.dart';
import 'package:fliq_mobile/features/future/profile_capsules.dart';
import 'package:fliq_mobile/features/inbox/chat_widgets.dart';
import 'package:fliq_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/fake_video_player.dart';
import '../../helpers/in_memory_token_storage.dart';

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.tap(find.byKey(Key(key)));
  await tester.pump();
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

UploadFile _file(String name, String type) => UploadFile(
  name: name,
  contentType: type,
  length: 4,
  open: () => Stream.value([1, 2, 3, 4]),
);

Widget _screen(FakeFliqServer server, Widget home) {
  final storage = InMemoryTokenStorage('tok-1');
  final api = ApiClient(
    baseUrl: 'http://test/api',
    tokenStorage: storage,
    client: server.client,
  );
  return MultiProvider(
    providers: [
      Provider<FliqApi>.value(value: FliqApi(api)),
      Provider<CapsuleMediaSources>.value(
        value: CapsuleMediaSources(
          pickPhotoOrVideo: () async => _file('beach.jpg', 'image/jpeg'),
          pickAudioFile: () async => _file('song.m4a', 'audio/mp4'),
        ),
      ),
    ],
    child: MaterialApp(home: home),
  );
}

void _tall(WidgetTester tester) {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

Map<String, dynamic> _item(
  String id,
  String kind, {
  String? text,
  String? url,
  String by = 'bob',
  bool mine = false,
}) => {
  'id': id,
  'kind': kind,
  'text': text,
  'url': url,
  'addedBy': userJson(id: 'id-$by', username: by),
  'mine': mine,
};

Map<String, dynamic> _capsule({
  required String id,
  required bool locked,
  List<Map<String, dynamic>> items = const [],
  int? itemCount,
  bool isMine = false,
  String? myRole,
  String audience = 'people',
  List<Map<String, dynamic>> people = const [],
}) => {
  'id': id,
  'title': 'For 2030',
  'occasion': 'graduation',
  'audience': audience,
  'unlockAt': locked
      ? DateTime.now().add(const Duration(days: 400)).toUtc().toIso8601String()
      : '2026-12-01T09:00:00Z',
  'createdAt': '2025-12-01T09:00:00Z',
  'locked': locked,
  'isMine': isMine,
  'myRole': myRole ?? (isMine ? 'owner' : 'recipient'),
  'canAdd': locked && (isMine || myRole == 'contributor'),
  'itemCount': itemCount ?? items.length,
  'items': items,
  'people': people,
  'owner': isMine ? userJson() : userJson(id: 'id-bob', username: 'bob'),
};

void main() {
  setUp(() {
    FakeVideoPlayer.install();
  });

  testWidgets(
    'seal a capsule with a note, a photo, audio, an occasion and two people',
    (tester) async {
      _tall(tester);
      final server = FakeFliqServer();
      await tester.pumpWidget(_screen(server, const FutureScreen()));
      await _settle(tester);
      expect(find.text('No capsules yet'), findsOneWidget);

      await tester.tap(find.byKey(const Key('future_new')));
      await _settle(tester);
      await tester.enterText(
        find.byKey(const Key('capsule_title')),
        'Happy New Year!',
      );
      await tester.tap(find.byKey(const Key('occasion_new_year')));
      await tester.enterText(
        find.byKey(const Key('capsule_note_field')),
        'We did it!',
      );

      // A photo, then an audio file.
      await _tap(tester, 'capsule_attach');
      await _settle(tester);
      await tester.tap(find.byKey(const Key('add_media')));
      await _settle(tester);
      await _tap(tester, 'capsule_attach');
      await _settle(tester);
      await tester.tap(find.byKey(const Key('add_audio_file')));
      await _settle(tester);
      expect(find.text('Photo'), findsOneWidget);
      expect(find.text('Audio clip'), findsOneWidget);

      await _tap(tester, 'audience_people');
      await tester.enterText(find.byKey(const Key('capsule_person')), '@bob');
      await _tap(tester, 'capsule_person_add');
      await tester.enterText(find.byKey(const Key('capsule_person')), 'cara');
      await _tap(tester, 'capsule_person_add');
      await _settle(tester);
      // Cara can add to it.
      await _tap(tester, 'person_role_cara');
      await _settle(tester);
      expect(find.text('@cara · Can add to it'), findsOneWidget);
      expect(find.text('@bob · Receives it'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('capsule_seal')));
      await tester.tap(find.byKey(const Key('capsule_seal')));
      await _settle(tester);

      expect(server.hits('PUT', '/put/capsule'), hasLength(2));
      final made =
          jsonDecode(server.hits('POST', '/capsules').single.body) as Map;
      expect(made['title'], 'Happy New Year!');
      expect(made['occasion'], 'new_year');
      final items = (made['items'] as List).cast<Map>();
      expect(items[0], {'kind': 'text', 'text': 'We did it!'});
      expect(items[1]['kind'], 'image');
      expect(items[2]['kind'], 'audio');
      expect(made['audience'], 'people');
      expect(made['people'], [
        {'username': 'bob', 'role': 'recipient'},
        {'username': 'cara', 'role': 'contributor'},
      ]);
      // New Year: midnight on the next 1 January.
      final unlock = DateTime.parse(made['unlockAt'] as String).toLocal();
      expect((unlock.month, unlock.day, unlock.hour), (1, 1, 0));
      expect(unlock.year, DateTime.now().year + 1);

      // Back on the list, sealed.
      expect(find.text('Happy New Year!'), findsOneWidget);
      expect(find.textContaining('3 things'), findsOneWidget);
    },
  );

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

  testWidgets('a contributor sees only their own part and adds a note', (
    tester,
  ) async {
    _tall(tester);
    final server = FakeFliqServer()
      ..capsules.add(
        _capsule(
          id: 'cap1',
          locked: true,
          myRole: 'contributor',
          itemCount: 3,
          items: [
            _item(
              'i1',
              'text',
              text: 'My secret wish',
              by: 'alice',
              mine: true,
            ),
          ],
        ),
      );
    await tester.pumpWidget(
      _screen(server, const CapsuleScreen(capsuleId: 'cap1')),
    );
    await _settle(tester);
    expect(find.byKey(const Key('capsule_countdown')), findsOneWidget);
    expect(find.text('1 year'), findsOneWidget);
    expect(find.textContaining('3 things sealed inside'), findsOneWidget);
    expect(find.text('My secret wish'), findsOneWidget);
    expect(find.byKey(const Key('capsule_leave')), findsOneWidget);
    expect(find.byKey(const Key('capsule_delete')), findsNothing);

    await tester.tap(find.byKey(const Key('capsule_add')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('add_note')));
    await _settle(tester);
    await tester.enterText(
      find.byKey(const Key('add_note_field')),
      'Proud of you',
    );
    await tester.tap(find.byKey(const Key('add_note_ok')));
    await _settle(tester);
    final added = jsonDecode(
      server.hits('POST', '/capsules/cap1/items').single.body,
    ) as Map;
    expect(added, {'kind': 'text', 'text': 'Proud of you'});
    expect(find.text('Proud of you'), findsOneWidget);

    // Take your own note back out.
    await tester.tap(find.byKey(const Key('capsule_item_remove_i1')));
    await _settle(tester);
    expect(server.hits('DELETE', '/capsules/cap1/items/i1'), hasLength(1));
    expect(find.text('My secret wish'), findsNothing);
    await tester.pumpWidget(const SizedBox()); // stops the countdown timer
  });

  testWidgets('a recipient sees a sealed capsule with nothing to add', (
    tester,
  ) async {
    final server = FakeFliqServer()
      ..capsules.add(_capsule(id: 'cap1', locked: true, itemCount: 2));
    await tester.pumpWidget(
      _screen(server, const CapsuleScreen(capsuleId: 'cap1')),
    );
    await _settle(tester);
    expect(find.textContaining('not even its maker'), findsOneWidget);
    expect(find.byKey(const Key('capsule_add')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the owner changes who receives it and who can add', (
    tester,
  ) async {
    _tall(tester);
    final server = FakeFliqServer()
      ..capsules.add(
        _capsule(
          id: 'cap1',
          locked: true,
          isMine: true,
          items: [_item('i1', 'text', text: 'hi', by: 'alice', mine: true)],
          people: [
            {
              'user': userJson(id: 'id-bob', username: 'bob'),
              'role': 'recipient',
            },
          ],
        ),
      );
    await tester.pumpWidget(
      _screen(server, const CapsuleScreen(capsuleId: 'cap1')),
    );
    await _settle(tester);
    expect(find.text('Receives it · tap to switch'), findsOneWidget);

    // Tap the name (the floating "Add to it" button sits on the right).
    await tester.tap(find.text('@bob'));
    await _settle(tester);
    expect(jsonDecode(server.hits('PATCH', '/capsules/cap1').last.body), {
      'setRoles': [
        {'username': 'bob', 'role': 'contributor'},
      ],
    });
    expect(find.text('Can add to it · tap to switch'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('capsule_invite_field')),
      '@cara',
    );
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -400),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('capsule_invite_contributor')));
    await _settle(tester);
    expect(jsonDecode(server.hits('PATCH', '/capsules/cap1').last.body), {
      'addPeople': [
        {'username': 'cara', 'role': 'contributor'},
      ],
    });
    expect(find.text('@cara'), findsOneWidget);

    await tester.tap(find.byKey(const Key('capsule_person_remove_bob')));
    await _settle(tester);
    expect(jsonDecode(server.hits('PATCH', '/capsules/cap1').last.body), {
      'removePeople': ['bob'],
    });
    expect(find.text('@bob'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an open capsule shows every note, photo and audio clip', (
    tester,
  ) async {
    _tall(tester);
    final server = FakeFliqServer()
      ..capsules.add(
        _capsule(
          id: 'cap2',
          locked: false,
          items: [
            _item('n1', 'text', text: 'Hello from 2026'),
            _item('p1', 'image', url: 'https://media.test/capsules/u1/1.jpg'),
            _item('a1', 'audio', url: 'https://media.test/capsules/u1/2.m4a'),
            _item('n2', 'text', text: 'Proud of you', by: 'cara'),
          ],
        ),
      );
    await tester.pumpWidget(
      _screen(server, const CapsuleScreen(capsuleId: 'cap2')),
    );
    await _settle(tester);
    expect(find.text('Hello from 2026'), findsOneWidget);
    expect(find.byKey(const Key('capsule_image_p1')), findsOneWidget);
    expect(find.byKey(const Key('capsule_audio_a1')), findsOneWidget);
    expect(find.text('Proud of you'), findsOneWidget);
    expect(find.text('From @cara'), findsOneWidget);
    expect(find.text('From @bob'), findsOneWidget);
    expect(find.byKey(const Key('capsule_delete')), findsNothing);
  });

  testWidgets('the owner cancels a sealed capsule', (tester) async {
    final server = FakeFliqServer()
      ..capsules.add(
        _capsule(
          id: 'cap3',
          locked: true,
          isMine: true,
          items: [_item('i', 'text', text: 'x', mine: true)],
        ),
      );
    await tester.pumpWidget(_screen(server, const FutureScreen()));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('capsule_cap3')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('capsule_delete')));
    await _settle(tester);
    expect(find.text('Cancel this capsule?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('capsule_confirm')));
    await _settle(tester);
    expect(server.hits('DELETE', '/capsules/cap3'), hasLength(1));
    expect(find.text('No capsules yet'), findsOneWidget);
  });

  testWidgets('an opened capsule in a chat opens the capsule', (tester) async {
    final server = FakeFliqServer()
      ..capsules.add(
        _capsule(
          id: 'cap9',
          locked: false,
          items: [_item('n', 'text', text: 'Surprise!')],
        ),
      );
    final message = ChatMessage.fromJson({
      'id': 'm1',
      'type': 'capsule',
      'text': 'For 2030',
      'capsuleId': 'cap9',
      'createdAt': '2026-12-01T09:00:00Z',
      'sender': userJson(id: 'id-bob', username: 'bob'),
      'reactions': [],
    });
    await tester.pumpWidget(
      _screen(
        server,
        Scaffold(
          body: ChatBubble(message: message, mine: false, myId: 'u1'),
        ),
      ),
    );
    await _settle(tester);
    expect(find.text('A time capsule opened'), findsOneWidget);
    await tester.tap(find.byKey(const Key('capsule_message_open_m1')));
    await _settle(tester);
    expect(find.text('Surprise!'), findsOneWidget);
  });

  testWidgets('public capsules show on a profile', (tester) async {
    final pub = _capsule(id: 'cap5', locked: true, audience: 'public');
    final server = FakeFliqServer()..capsules.add(pub);
    await tester.pumpWidget(
      _screen(
        server,
        const Scaffold(body: ProfileCapsulesChip(username: 'bob')),
      ),
    );
    await _settle(tester);
    expect(find.text('1 time capsule · 1 sealed'), findsOneWidget);
    expect(
      server.requests.any(
        (r) =>
            r.url.queryParameters['user'] == 'bob' &&
            r.url.queryParameters['box'] == 'public',
      ),
      isTrue,
    );
    await tester.tap(find.byKey(const Key('profile_capsules')));
    await _settle(tester);
    expect(find.byKey(const Key('capsule_cap5')), findsOneWidget);
  });

  testWidgets('an opened-capsule notification opens the capsule', (
    tester,
  ) async {
    final server = FakeFliqServer()
      ..capsuleNotification = true
      ..capsules.add(
        _capsule(
          id: 'cap-open',
          locked: false,
          items: [_item('n', 'text', text: 'Surprise!')],
        ),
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

  test('capsule words read naturally', () {
    final now = DateTime(2026, 1, 1);
    expect(timeUntil(DateTime(2031, 1, 2), now: now), '5 years');
    expect(timeUntil(DateTime(2026, 4, 15), now: now), '3 months');
    expect(timeUntil(DateTime(2026, 1, 4), now: now), '3 days');
    expect(timeUntil(DateTime(2026, 1, 1, 2, 5), now: now), '2 h 5 min');
    expect(CapsuleAudience.from('public'), CapsuleAudience.everyone);
    expect(CapsuleOccasion.from('new_year'), CapsuleOccasion.newYear);
    expect(CapsuleRole.from('contributor'), CapsuleRole.contributor);
    expect(
      FliqNotification.fromJson({
        'id': 'n',
        'type': 'capsule_failed',
        'commentText': '@bob',
        'createdAt': '2026-12-01T09:00:00Z',
      }).sentence,
      "We couldn't deliver your time capsule to @bob.",
    );
  });
}
