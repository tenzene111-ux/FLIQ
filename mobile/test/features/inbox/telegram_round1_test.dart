import 'dart:convert';
import 'dart:io';

import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/auth/fliq_user.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/create/voice.dart';
import 'package:fliq_mobile/features/inbox/chat_screen.dart';
import 'package:fliq_mobile/features/inbox/chat_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/in_memory_token_storage.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

class _FakeRecorder implements VoiceRecorder {
  String? path;

  @override
  Future<bool> start(String path) async {
    this.path = path;
    return true;
  }

  @override
  Future<String?> stop() async {
    File(path!).writeAsBytesSync(List.filled(256, 1));
    return path;
  }

  @override
  Future<void> dispose() async {}
}

Future<FakeFliqServer> _openChat(
  WidgetTester tester, {
  FakeFliqServer? server,
  PickChatMedia? picker,
  VoiceRecorder? recorder,
}) async {
  final s = server ?? FakeFliqServer();
  final storage = InMemoryTokenStorage('tok-1');
  final client = ApiClient(
    baseUrl: 'http://test/api',
    tokenStorage: storage,
    client: s.client,
  );
  final auth = AuthState(
    repository: AuthRepository(apiClient: client, tokenStorage: storage),
  )..user = FliqUser(id: 'u1', username: 'alice', displayName: 'Alice');
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<FliqApi>.value(value: FliqApi(client)),
        ChangeNotifierProvider<AuthState>.value(value: auth),
        if (picker != null) Provider<PickChatMedia>.value(value: picker),
        if (recorder != null)
          Provider<VoiceRecorder Function()>.value(value: () => recorder),
      ],
      child: const MaterialApp(
        home: ChatScreen(
          conversationId: 'conv1',
          title: 'Bob',
          username: 'bob',
        ),
      ),
    ),
  );
  await _settle(tester);
  return s;
}

/// Lets real file reads and uploads finish between frames.
Future<void> _realWait(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Map<String, dynamic> _mine(String id, String text, String at) => {
  'id': id,
  'conversationId': 'conv1',
  'type': 'text',
  'text': text,
  'isDeleted': false,
  'createdAt': at,
  'sender': userJson(),
};

Future<void> _longPress(WidgetTester tester, String text) async {
  await tester.longPress(find.text(text));
  await _settle(tester);
}

void main() {
  test('last seen reads like Telegram', () {
    final now = DateTime(2026, 12, 17, 18, 0);
    expect(lastSeenText(null, online: true), 'online');
    expect(
      lastSeenText(DateTime(2026, 12, 17, 17, 55), online: false, now: now),
      'last seen 5 minutes ago',
    );
    expect(
      lastSeenText(DateTime(2026, 12, 16, 9, 5), online: false, now: now),
      startsWith('last seen yesterday at'),
    );
  });

  testWidgets('online status, read ticks and typing', (tester) async {
    final server = FakeFliqServer()
      ..chat.add(_mine('m2', 'Seen one', '2026-12-12T10:01:00Z'))
      ..chat.add(_mine('m3', 'Not yet', '2026-12-12T10:05:00Z'));
    server.chatDetails
      ..['online'] = true
      ..['otherLastReadAt'] = '2026-12-12T10:02:00Z';
    await _openChat(tester, server: server);

    expect(find.text('online'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('bubble_m2')),
        matching: find.byKey(const Key('tick_seen')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('bubble_m3')),
        matching: find.byKey(const Key('tick_sent')),
      ),
      findsOneWidget,
    );

    server.otherTyping = true;
    await tester.pump(const Duration(seconds: 4));
    await _settle(tester);
    expect(find.text('typing…'), findsOneWidget);
  });

  testWidgets('reply, react, edit and delete from the message menu', (
    tester,
  ) async {
    final server = FakeFliqServer()
      ..chat.add(
        _mine('m2', 'Typo here', DateTime.now().toUtc().toIso8601String()),
      );
    await _openChat(tester, server: server);

    // React with a heart on Bob's message.
    await _longPress(tester, 'Hey Alice!');
    await tester.tap(find.byKey(const Key('react_❤️')));
    await _settle(tester);
    expect(server.hits('POST', '/messages/m1/react'), hasLength(1));
    expect(find.byKey(const Key('reaction_❤️')), findsOneWidget);

    // Reply to it.
    await _longPress(tester, 'Hey Alice!');
    await tester.tap(find.byKey(const Key('msg_reply')));
    await _settle(tester);
    expect(find.byKey(const Key('chat_context_bar')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('chat_input')), 'Hi back');
    await tester.pump();
    await tester.tap(find.byKey(const Key('chat_send')));
    await _settle(tester);
    final sent = jsonDecode(
      server.hits('POST', '/conversations/conv1/messages').last.body,
    );
    expect(sent['replyToId'], 'm1');

    // Edit my own message.
    await _longPress(tester, 'Typo here');
    await tester.tap(find.byKey(const Key('msg_edit')));
    await _settle(tester);
    await tester.enterText(find.byKey(const Key('chat_input')), 'Fixed text');
    await tester.pump();
    await tester.tap(find.byKey(const Key('chat_send')));
    await _settle(tester);
    expect(server.hits('PATCH', '/messages/m2'), hasLength(1));
    expect(find.text('Fixed text'), findsOneWidget);
    expect(find.textContaining('edited'), findsOneWidget);

    // Delete it for everyone.
    await _longPress(tester, 'Fixed text');
    await tester.tap(find.byKey(const Key('msg_delete')));
    await _settle(tester);
    final confirm = find.widgetWithText(TextButton, 'Delete');
    if (confirm.evaluate().isNotEmpty) {
      await tester.tap(confirm.last);
      await _settle(tester);
    }
    expect(server.hits('DELETE', '/messages/m2'), hasLength(1));
    expect(find.text('Message deleted'), findsOneWidget);
  });

  testWidgets('message requests can be accepted; chats can be muted', (
    tester,
  ) async {
    final server = FakeFliqServer();
    server.chatDetails['isRequest'] = true;
    await _openChat(tester, server: server);

    expect(find.byKey(const Key('request_banner')), findsOneWidget);
    await tester.tap(find.byKey(const Key('request_accept')));
    await _settle(tester);
    expect(server.hits('POST', '/conversations/conv1/accept'), hasLength(1));
    expect(find.byKey(const Key('request_banner')), findsNothing);

    await tester.tap(find.byKey(const Key('chat_more')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('chat_mute')));
    await _settle(tester);
    expect(server.hits('POST', '/conversations/conv1/mute'), hasLength(1));
    expect(server.chatDetails['myMuted'], isTrue);
  });

  testWidgets('photos from the gallery are sent as photo messages', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('chat');
    final photo = File('${dir.path}/pic.jpg')
      ..writeAsBytesSync(List.filled(128, 7));
    final server = await _openChat(
      tester,
      picker: () async => XFile(photo.path),
    );

    await tester.tap(find.byKey(const Key('chat_attach')));
    await _realWait(tester);
    final sent = jsonDecode(
      server.hits('POST', '/conversations/conv1/messages').single.body,
    );
    expect(sent['type'], 'image');
    expect(sent['mediaUrl'], 'https://media.test/chat/1');
    expect(find.byKey(const Key('chat_photo')), findsOneWidget);
  });

  testWidgets('hold the mic to send a voice message', (tester) async {
    final recorder = _FakeRecorder();
    final server = await _openChat(tester, recorder: recorder);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('chat_mic'))),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await _realWait(tester);
    expect(find.byKey(const Key('recording_bar')), findsOneWidget);
    // Recording length is measured on the real clock.
    await _realWait(tester);
    await gesture.up();
    await _realWait(tester);

    final sent = jsonDecode(
      server.hits('POST', '/conversations/conv1/messages').single.body,
    );
    expect(sent['type'], 'audio');
    expect(find.byKey(const Key('voice_play')), findsOneWidget);
  });
}
