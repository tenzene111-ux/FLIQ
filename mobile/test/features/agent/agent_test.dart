import 'dart:convert';

import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/agent/agent_chat_screen.dart';
import 'package:fliq_mobile/features/agent/agent_setup_screen.dart';
import 'package:fliq_mobile/features/agent/profile_agent.dart';
import 'package:fliq_mobile/core/models/agent.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import '../../helpers/in_memory_token_storage.dart';

/// A FLIQ server for AGENT: Liam's AI, a visitor's chat, and the owner's
/// dashboard.
class _AgentServer {
  final requests = <http.Request>[];
  bool enabled = false;
  String name = 'Liam Carter\'s AI';
  String audience = 'mutuals';
  bool canAsk = true;
  int freeLeft = 3;
  bool outOfFree = false;
  final answers = <Map<String, dynamic>>[];
  final chat = <Map<String, dynamic>>[];
  bool blocked = false;

  Map<String, dynamic> dashboard() => {
    'agent': {
      'enabled': enabled,
      'name': name,
      'greeting': 'Hi! Ask me about Liam\'s videos.',
      'personality': '',
      'style': 'friendly',
      'audience': audience,
      'answerWhen': 'always',
      'knowProfile': true,
      'knowVideos': true,
      'videoIds': <String>[],
      'notes': '',
      'recommend': true,
      'blockedIds': blocked ? ['id-demo'] : <String>[],
    },
    'aiAvailable': true,
    'freePerDay': 3,
    'coinPrice': 1,
    'stats': {
      'conversations': 1,
      'questionsThisWeek': 4,
      'approvedThisWeek': 1,
      'paidQuestions': 0,
    },
    'answers': answers,
  };

  Map<String, dynamic> reply(
    String id,
    String text,
    String kind,
    String label,
  ) => {
    'id': id,
    'role': 'agent',
    'text': text,
    'kind': kind,
    'label': label,
    'videos': kind == 'ai'
        ? [
            {'id': 'v1', 'caption': 'Easy pasta recipe', 'thumbnailUrl': ''},
          ]
        : [],
    'paid': false,
    'createdAt': '2026-12-19T10:00:00Z',
  };

  http.Client get client => MockClient((req) async {
    requests.add(req);
    final p = req.url.path.replaceFirst('/api', '');
    final body = req.body.isEmpty
        ? <String, dynamic>{}
        : (jsonDecode(req.body) as Map).cast<String, dynamic>();
    Object out = {};
    var status = 200;
    if (p == '/agent' && req.method == 'GET') {
      out = dashboard();
    } else if (p == '/agent' && req.method == 'PATCH') {
      if (body['enabled'] is bool) enabled = body['enabled'] as bool;
      if (body['audience'] is String) audience = body['audience'] as String;
      if (body['name'] is String) {
        final n = (body['name'] as String).trim();
        name = n.endsWith('AI') ? n : '$n AI';
      }
      out = dashboard();
    } else if (p == '/agent/answers' && req.method == 'POST') {
      final a = {
        'id': 'a${answers.length + 1}',
        'question': body['question'],
        'answer': body['answer'],
        'enabled': true,
        'uses': 0,
      };
      answers.add(a);
      out = {'answer': a};
      status = 201;
    } else if (p == '/agent/conversations' && req.method == 'GET') {
      out = {
        'conversations': [
          {
            'id': 'c1',
            'visitor': {
              'id': 'id-demo',
              'username': 'demo',
              'displayName': 'Demo',
            },
            'blocked': blocked,
            'lastText': 'any cooking videos?',
            'count': 4,
            'updatedAt': '2026-12-19T10:00:00Z',
          },
        ],
      };
    } else if (p == '/agent/conversations/c1' && req.method == 'GET') {
      out = {
        'messages': [
          {
            'id': 'q1',
            'role': 'visitor',
            'text': 'any cooking videos?',
            'kind': 'ai',
            'label': null,
            'videos': [],
            'paid': false,
            'createdAt': '2026-12-19T10:00:00Z',
          },
          reply('r1', 'Liam has a pasta recipe video.', 'ai', 'AI-generated'),
        ],
      };
    } else if (p == '/agent/blocked' && req.method == 'POST') {
      blocked = body['blocked'] == true;
      out = {
        'blockedIds': blocked ? ['id-demo'] : [],
      };
    } else if (p == '/agent/try' && req.method == 'POST') {
      out = {
        'preview': true,
        'reply': reply(
          'preview',
          'Every Friday!',
          'approved',
          'AI · answer approved by the creator',
        ),
      };
    } else if (p == '/agent/u/liam' && req.method == 'GET') {
      out = enabled
          ? {
              'agent': {
                'name': name,
                'greeting': 'Hi! Ask me about Liam\'s videos.',
                'style': 'friendly',
                'owner': {
                  'username': 'liam',
                  'displayName': 'Liam',
                  'avatarUrl': null,
                },
              },
              'canAsk': canAsk,
              'reason': canAsk
                  ? null
                  : 'Only people who follow each other can ask this AI.',
              'freeLeft': freeLeft,
              'coinPrice': 1,
              'aiAvailable': true,
            }
          : {'agent': null};
    } else if (p == '/agent/u/liam/chat' && req.method == 'GET') {
      out = {'messages': chat};
    } else if (p == '/agent/u/liam/chat' && req.method == 'DELETE') {
      chat.clear();
      out = {'deleted': true};
    } else if (p == '/agent/u/liam/ask' && req.method == 'POST') {
      if (outOfFree) {
        status = 402;
        out = {
          'error': 'You\'ve used your 3 free questions today. Each one now costs 1 coin.',
        };
      } else {
        freeLeft = freeLeft > 0 ? freeLeft - 1 : 0;
        final added = [
          {
            'id': 'q${chat.length}',
            'role': 'visitor',
            'text': body['q'],
            'kind': 'ai',
            'label': null,
            'videos': [],
            'paid': false,
            'createdAt': '2026-12-19T10:00:00Z',
          },
          reply(
            'r${chat.length}',
            'Liam posts cooking videos. Try this one.',
            'ai',
            'AI-generated',
          ),
        ];
        chat.addAll(added);
        out = {'messages': added, 'freeLeft': freeLeft};
      }
    } else {
      status = 404;
      out = {'error': 'Not found'};
    }
    return http.Response(
      jsonEncode(out),
      status,
      headers: {'content-type': 'application/json'},
    );
  });
}

Widget _app(_AgentServer s, Widget home) => Provider<FliqApi>.value(
  value: FliqApi(
    ApiClient(
      baseUrl: 'http://test/api',
      tokenStorage: InMemoryTokenStorage('tok-1'),
      client: s.client,
    ),
  ),
  child: MaterialApp(home: Scaffold(body: home)),
);

Future<void> _settle(WidgetTester tester, [int steps = 8]) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _press(WidgetTester tester, Finder f) async {
  await tester.tap(f);
  await _settle(tester);
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  if (f.evaluate().isEmpty && find.byType(ListView).evaluate().isNotEmpty) {
    await tester.dragUntilVisible(
      f,
      find.byType(ListView).first,
      const Offset(0, -250),
    );
  }
  await tester.ensureVisible(f);
  await tester.tap(f);
  await _settle(tester);
}

Iterable<String> _calls(_AgentServer s) =>
    s.requests.map((r) => '${r.method} ${r.url.path.replaceFirst('/api', '')}');

void main() {
  testWidgets('a profile without an AI shows nothing', (tester) async {
    final s = _AgentServer();
    await tester.pumpWidget(
      _app(s, const ProfileAgentButton(username: 'liam')),
    );
    await _settle(tester);
    expect(find.byKey(const Key('profile_agent')), findsNothing);
  });

  testWidgets('a profile with an AI says it is AI, not the person', (
    tester,
  ) async {
    final s = _AgentServer()..enabled = true;
    await tester.pumpWidget(
      _app(s, const ProfileAgentButton(username: 'liam')),
    );
    await _settle(tester);
    expect(find.byKey(const Key('profile_agent')), findsOneWidget);
    expect(find.text('AI replies, not Liam'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('profile_agent')));
    expect(find.byType(AgentChatScreen), findsOneWidget);
    expect(
      find.textContaining('You\'re talking to an AI, not Liam'),
      findsOneWidget,
    );
  });

  testWidgets('asking shows the answer labelled AI, with a video', (
    tester,
  ) async {
    final s = _AgentServer()..enabled = true;
    await tester.pumpWidget(
      _app(s, const ProfileAgentButton(username: 'liam')),
    );
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('profile_agent')));
    expect(find.text('3 free AI answers left today'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('agent_input')),
      'any cooking videos?',
    );
    await _tap(tester, find.byKey(const Key('agent_send')));
    expect(_calls(s), contains('POST /agent/u/liam/ask'));
    expect(
      find.text('Liam posts cooking videos. Try this one.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('agent_label_r0')), findsOneWidget);
    expect(find.text('AI-generated'), findsOneWidget);
    expect(find.byKey(const Key('agent_video_v1')), findsOneWidget);
    expect(find.text('2 free AI answers left today'), findsOneWidget);
  });

  testWidgets('an AI reply is never shown without its label', (tester) async {
    final m = AgentMessage.fromJson({
      'id': 'x',
      'role': 'agent',
      'text': 'hi',
      'kind': 'ai',
    });
    expect(m.label, 'AI-generated');
  });

  testWidgets('out of free questions explains the coin price', (tester) async {
    final s = _AgentServer()
      ..enabled = true
      ..freeLeft = 0
      ..outOfFree = true;
    await tester.pumpWidget(
      _app(s, const ProfileAgentButton(username: 'liam')),
    );
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('profile_agent')));
    expect(find.textContaining('1 coin each'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('agent_input')), 'hi');
    await _tap(tester, find.byKey(const Key('agent_send')));
    expect(find.byKey(const Key('agent_out_of_free')), findsOneWidget);
    expect(find.textContaining('message Liam for free'), findsOneWidget);
  });

  testWidgets('people who may not ask are told why', (tester) async {
    final s = _AgentServer()
      ..enabled = true
      ..canAsk = false;
    await tester.pumpWidget(
      _app(s, const ProfileAgentButton(username: 'liam')),
    );
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('profile_agent')));
    expect(find.byKey(const Key('agent_input')), findsNothing);
    expect(find.textContaining('follow each other'), findsOneWidget);
  });

  testWidgets('a visitor can delete their chat', (tester) async {
    final s = _AgentServer()..enabled = true;
    await tester.pumpWidget(
      _app(s, const ProfileAgentButton(username: 'liam')),
    );
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('profile_agent')));
    await tester.enterText(find.byKey(const Key('agent_input')), 'hi');
    await _tap(tester, find.byKey(const Key('agent_send')));
    await _tap(tester, find.byKey(const Key('agent_chat_more')));
    await _tap(tester, find.byKey(const Key('agent_chat_clear')));
    expect(_calls(s), contains('DELETE /agent/u/liam/chat'));
    expect(find.text('Liam posts cooking videos. Try this one.'), findsNothing);
  });

  testWidgets('your own profile links to your AI setup', (tester) async {
    final s = _AgentServer();
    await tester.pumpWidget(_app(s, const AgentHeaderButton()));
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('profile_agent_setup')));
    expect(find.byType(AgentSetupScreen), findsOneWidget);
    expect(find.text('Your AI is off'), findsOneWidget);
  });

  testWidgets('the owner turns it on, names it and picks who can ask', (
    tester,
  ) async {
    final s = _AgentServer();
    await tester.pumpWidget(_app(s, const AgentSetupScreen()));
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('agent_enabled')));
    expect(s.enabled, isTrue);
    expect(find.textContaining('is on'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('agent_name')), 'Chef Liam');
    await _tap(tester, find.byKey(const Key('agent_save')));
    expect(s.name, 'Chef Liam AI');
    await _tap(tester, find.byKey(const Key('agent_audience_followers')));
    expect(s.audience, 'followers');
    await tester.enterText(
      find.byKey(const Key('agent_try_input')),
      'when do you post?',
    );
    await _tap(tester, find.byKey(const Key('agent_try')));
    expect(find.text('Every Friday!'), findsOneWidget);
    expect(find.text('AI · answer approved by the creator'), findsOneWidget);
  });

  testWidgets('the owner adds an approved answer', (tester) async {
    final s = _AgentServer();
    await tester.pumpWidget(_app(s, const AgentSetupScreen()));
    await _settle(tester);
    await _press(tester, find.byKey(const Key('agent_tab_answers')));
    await _press(tester, find.byKey(const Key('agent_add_answer')));
    await tester.enterText(
      find.byKey(const Key('agent_answer_q')),
      'When do you post?',
    );
    await tester.enterText(
      find.byKey(const Key('agent_answer_a')),
      'Every Friday',
    );
    await _press(tester, find.byKey(const Key('agent_answer_save')));
    expect(s.answers.single['answer'], 'Every Friday');
    expect(find.text('When do you post?'), findsOneWidget);
  });

  testWidgets('the owner reads a chat and stops that person asking', (
    tester,
  ) async {
    final s = _AgentServer()..enabled = true;
    await tester.pumpWidget(_app(s, const AgentSetupScreen()));
    await _settle(tester);
    await _press(tester, find.byKey(const Key('agent_tab_chats')));
    await _tap(tester, find.byKey(const Key('agent_conv_c1')));
    expect(find.text('Liam has a pasta recipe video.'), findsOneWidget);
    expect(find.text('AI-generated'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('agent_conv_more')));
    await _tap(tester, find.byKey(const Key('agent_conv_block')));
    expect(s.blocked, isTrue);
  });
}
