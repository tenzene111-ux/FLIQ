import 'dart:convert';

import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/auth/fliq_user.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/inbox/chat_screen.dart';
import 'package:fliq_mobile/main.dart';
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

Map<String, dynamic> _chatWith(String id, String username) => {
  'id': id,
  'isGroup': false,
  'user': userJson(id: 'id-$username', username: username),
  'online': false,
  'lastMessage': {
    'text': 'Hello from $username',
    'type': 'text',
    'createdAt': '2026-12-12T09:00:00Z',
    'senderId': 'id-$username',
  },
  'unreadCount': 0,
};

Future<FakeFliqServer> _openInbox(
  WidgetTester tester, [
  FakeFliqServer? server,
]) async {
  final s = server ?? FakeFliqServer();
  final storage = InMemoryTokenStorage('tok-1');
  await tester.pumpWidget(
    FliqApp(
      tokenStorage: storage,
      apiClient: ApiClient(
        baseUrl: 'http://test/api',
        tokenStorage: storage,
        client: s.client,
      ),
    ),
  );
  await _settle(tester);
  await tester.tap(find.byKey(const Key('inbox_tab')));
  await _settle(tester);
  return s;
}

Future<void> _openChat(
  WidgetTester tester,
  FakeFliqServer server, {
  bool isGroup = false,
}) async {
  final storage = InMemoryTokenStorage('tok-1');
  final client = ApiClient(
    baseUrl: 'http://test/api',
    tokenStorage: storage,
    client: server.client,
  );
  final auth = AuthState(
    repository: AuthRepository(apiClient: client, tokenStorage: storage),
  )..user = FliqUser(id: 'u1', username: 'alice', displayName: 'Alice');
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<FliqApi>.value(value: FliqApi(client)),
        ChangeNotifierProvider<AuthState>.value(value: auth),
      ],
      child: MaterialApp(
        home: ChatScreen(
          conversationId: 'conv1',
          title: isGroup ? 'Trip' : 'Bob',
          username: isGroup ? null : 'bob',
          isGroup: isGroup,
        ),
      ),
    ),
  );
  await _settle(tester);
}

void main() {
  testWidgets('pin a chat to the top from the inbox', (tester) async {
    final server = await _openInbox(tester);
    await tester.longPress(find.byKey(const Key('chat_conv1')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('chat_action_pin')));
    await _settle(tester);

    final body = jsonDecode(
      server.hits('POST', '/conversations/conv1/pin').single.body,
    );
    expect(body['pinned'], isTrue);
    expect(find.byKey(const Key('chat_pinned_icon')), findsOneWidget);
  });

  testWidgets('archived chats move to their own list', (tester) async {
    final server = FakeFliqServer()
      ..extraChats.add(_chatWith('conv2', 'carol'));
    await _openInbox(tester, server);
    expect(find.byKey(const Key('chat_conv2')), findsOneWidget);
    expect(find.byKey(const Key('archived_row')), findsNothing);

    await tester.longPress(find.byKey(const Key('chat_conv2')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('chat_action_archive')));
    await _settle(tester);

    expect(find.byKey(const Key('chat_conv2')), findsNothing);
    expect(find.byKey(const Key('archived_row')), findsOneWidget);
    await tester.tap(find.byKey(const Key('archived_row')));
    await _settle(tester);
    expect(find.byKey(const Key('archived_conv2')), findsOneWidget);
  });

  testWidgets('search finds words in your messages', (tester) async {
    await _openInbox(tester);
    await tester.tap(find.byKey(const Key('inbox_search')));
    await _settle(tester);
    await tester.enterText(
      find.byKey(const Key('message_search_input')),
      'alice',
    );
    await tester.pump(const Duration(milliseconds: 400));
    await _settle(tester);
    expect(find.byKey(const Key('search_hit_m1')), findsOneWidget);
  });

  testWidgets('make a group with 2 people', (tester) async {
    final server = FakeFliqServer()
      ..extraChats.add(_chatWith('conv2', 'carol'));
    await _openInbox(tester, server);
    await tester.tap(find.byKey(const Key('new_message_button')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('new_group')));
    await _settle(tester);

    await tester.enterText(find.byKey(const Key('group_name')), 'Trip');
    await tester.tap(find.byKey(const Key('person_bob')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('person_carol')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('group_create')));
    await _settle(tester);

    expect(server.groupsCreated.single['name'], 'Trip');
    expect(server.groupsCreated.single['usernames'], ['bob', 'carol']);
  });

  testWidgets('Saved Messages opens your own chat', (tester) async {
    final server = await _openInbox(tester);
    await tester.tap(find.byKey(const Key('new_message_button')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('open_saved')));
    await _settle(tester);
    expect(server.hits('POST', '/conversations/saved'), hasLength(1));
    expect(find.text('Saved Messages'), findsWidgets);
  });

  testWidgets('pin a message and forward it', (tester) async {
    final server = FakeFliqServer()
      ..extraChats.add(_chatWith('conv2', 'carol'));
    await _openChat(tester, server);

    await tester.longPress(find.text('Hey Alice!'));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('msg_pin')));
    await _settle(tester);
    expect(find.byKey(const Key('pinned_bar')), findsOneWidget);
    expect(
      server.hits('POST', '/conversations/conv1/pinned-message'),
      hasLength(1),
    );

    await tester.longPress(find.text('Hey Alice!').last);
    await _settle(tester);
    await tester.tap(find.byKey(const Key('msg_forward')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('forward_conv2')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('forward_send')));
    await _settle(tester);
    final body = jsonDecode(
      server.hits('POST', '/messages/m1/forward').single.body,
    );
    expect(body['conversationIds'], ['conv2']);
  });

  testWidgets('group chats show names and group info', (tester) async {
    final server = FakeFliqServer();
    server.chatDetails
      ..['isGroup'] = true
      ..['name'] = 'Trip'
      ..['myRole'] = 'owner'
      ..['members'] = [
        {...userJson(), 'role': 'owner', 'isMe': true},
        {...userJson(id: 'id-bob', username: 'bob'), 'role': 'member'},
        {...userJson(id: 'id-carol', username: 'carol'), 'role': 'member'},
      ];
    await _openChat(tester, server, isGroup: true);

    expect(find.byKey(const Key('bubble_sender')), findsOneWidget);
    expect(find.text('3 members'), findsOneWidget);

    await tester.tap(find.byKey(const Key('chat_more')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('chat_group_info')));
    await _settle(tester);
    expect(find.byKey(const Key('group_info_name')), findsOneWidget);
    expect(find.byKey(const Key('member_carol')), findsOneWidget);
    expect(find.byKey(const Key('group_add_members')), findsOneWidget);
  });
}
