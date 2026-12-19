import 'dart:convert';

import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/discover/search_screen.dart';
import 'package:fliq_mobile/features/discover/video_list_screen.dart';
import 'package:fliq_mobile/features/memory/memory_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/in_memory_token_storage.dart';

/// A FLIQ server for MEMORY: off until turned on, then remembers a liked
/// video and a video Noah sent in a chat.
class _MemoryServer {
  _MemoryServer({this.enabled = false, this.aiSearch = true});
  final requests = <http.Request>[];
  bool enabled;
  bool paused = false;
  bool aiSearch;
  List<String> sources = ['liked', 'saved', 'watched', 'posted', 'comment'];
  int total = 0;

  Map<String, dynamic> overview() => {
    'enabled': enabled,
    'paused': paused,
    'sources': sources,
    'aiSearch': aiSearch,
    'lastIndexedAt': enabled ? '2026-12-19T09:00:00Z' : null,
    'counts': {
      for (final s in [
        'liked',
        'saved',
        'watched',
        'posted',
        'comment',
        'message',
      ])
        s: sources.contains(s) ? total ~/ 2 : 0,
    },
    'total': total,
    'embedded': aiSearch ? total : 0,
  };

  Map<String, dynamic> result(String id, {bool chat = false}) => {
    'id': id,
    'source': chat ? 'message' : 'liked',
    'sources': chat ? ['message'] : ['liked', 'watched'],
    'text': chat
        ? 'Noah (@noah) in your chat with Noah (@noah): "try this" and shared Video by Noah "Momo night"'
        : 'You liked Video by Noah (@noah) · "Easy pasta recipe"',
    'happenedAt': '2026-12-18T09:00:00Z',
    'conversationId': chat ? 'c1' : null,
    'messageId': chat ? 'm1' : null,
    'commentId': null,
    'video': {
      'id': chat ? 'v2' : 'v1',
      'caption': chat ? 'Momo night' : 'Easy pasta recipe',
      'thumbnailUrl': '',
      'postType': 'video',
      'user': userJson(id: 'id-noah', username: 'noah'),
    },
    'person': userJson(id: 'id-noah', username: 'noah'),
  };

  http.Client get client => MockClient((req) async {
    requests.add(req);
    final p = req.url.path.replaceFirst('/api', '');
    final body = req.body.isEmpty
        ? <String, dynamic>{}
        : (jsonDecode(req.body) as Map).cast<String, dynamic>();
    Map<String, dynamic> out = {};
    var status = 200;
    if (req.method == 'GET' && p == '/memory') {
      out = overview();
    } else if (req.method == 'PATCH' && p == '/memory/settings') {
      if (body['enabled'] is bool) enabled = body['enabled'] as bool;
      if (body['paused'] is bool) paused = body['paused'] as bool;
      if (body['sources'] is List)
        sources = (body['sources'] as List).cast<String>();
      if (!enabled) total = 0;
      out = overview();
    } else if (req.method == 'POST' && p == '/memory/refresh') {
      total = 12;
      out = {'added': 12, 'embedded': 12, ...overview()};
    } else if (req.method == 'POST' && p == '/memory/search') {
      final q = '${body['q']}';
      final chat = q.contains('sent');
      out = {
        'mode': aiSearch ? 'ai' : 'words',
        'understood': {
          'words': chat ? <String>[] : ['cooking'],
          'when': q.contains('last week') ? 'in the last week' : null,
          'from': null,
          'to': null,
          'sources': chat ? ['message'] : <String>[],
          'people': chat
              ? [
                  {'id': 'id-noah', 'username': 'noah', 'displayName': 'Noah'},
                ]
              : [],
        },
        'results': [result(chat ? 'r2' : 'r1', chat: chat)],
      };
    } else if (req.method == 'DELETE' && p.startsWith('/memory/items/')) {
      out = {'forgotten': true};
    } else if (req.method == 'DELETE' && p == '/memory/items') {
      total = 0;
      paused = true;
      out = {'deleted': 12, ...overview()};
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

Widget _app(_MemoryServer server, Widget home) => Provider<FliqApi>.value(
  value: FliqApi(
    ApiClient(
      baseUrl: 'http://test/api',
      tokenStorage: InMemoryTokenStorage('tok-1'),
      client: server.client,
    ),
  ),
  child: MaterialApp(home: home),
);

Future<void> _settle(WidgetTester tester, [int steps = 8]) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.tap(f);
  await _settle(tester);
}

Iterable<String> _calls(_MemoryServer s) =>
    s.requests.map((r) => '${r.method} ${r.url.path.replaceFirst('/api', '')}');

void main() {
  testWidgets('MEMORY is off until you turn it on, and says what it does', (
    tester,
  ) async {
    final server = _MemoryServer();
    await tester.pumpWidget(_app(server, const MemoryScreen()));
    await _settle(tester);
    expect(find.text('Find anything you\'ve seen on FLIQ'), findsOneWidget);
    expect(find.text('Only you can search your memory.'), findsOneWidget);
    expect(
      find.textContaining('Chats stay out unless you add them'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('memory_query')), findsNothing);

    await _tap(tester, find.byKey(const Key('memory_turn_on')));
    expect(
      _calls(server),
      containsAllInOrder(['PATCH /memory/settings', 'POST /memory/refresh']),
    );
    expect(
      jsonDecode(server.requests.firstWhere((r) => r.method == 'PATCH').body),
      {'enabled': true},
    );
    expect(find.byKey(const Key('memory_query')), findsOneWidget);
    expect(find.textContaining('12 things remembered'), findsOneWidget);
  });

  testWidgets(
    'a plain question shows how it was understood and what was found',
    (tester) async {
      final server = _MemoryServer(enabled: true)..total = 12;
      await tester.pumpWidget(_app(server, const MemoryScreen()));
      await _settle(tester);
      await tester.enterText(
        find.byKey(const Key('memory_query')),
        'the video noah sent me',
      );
      await _tap(tester, find.byKey(const Key('memory_go')));
      final search = server.requests.lastWhere(
        (r) => r.url.path.endsWith('/memory/search'),
      );
      expect(jsonDecode(search.body), {'q': 'the video noah sent me'});
      expect(find.byKey(const Key('memory_understood')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('memory_understood')),
          matching: find.text('Noah'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('memory_understood')),
          matching: find.text('Chat'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('memory_result_r2')), findsOneWidget);
      expect(find.textContaining('Momo night'), findsOneWidget);
    },
  );

  testWidgets('tapping a video result opens that video', (tester) async {
    final server = _MemoryServer(enabled: true)..total = 12;
    await tester.pumpWidget(_app(server, const MemoryScreen()));
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('memory_example_cooking')));
    await _tap(tester, find.byKey(const Key('memory_result_r1')));
    expect(find.byType(VideoListScreen), findsOneWidget);
    expect(_calls(server), contains('GET /videos/v1'));
  });

  testWidgets('search by meaning is labelled, and an example runs a search', (
    tester,
  ) async {
    final server = _MemoryServer(enabled: true)..total = 12;
    await tester.pumpWidget(_app(server, const MemoryScreen()));
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('memory_example_cooking')));
    expect(find.text('about “cooking”'), findsOneWidget);
    expect(find.byKey(const Key('memory_result_r1')), findsOneWidget);
    expect(find.text('Liked'), findsOneWidget);
    expect(find.text('Watched'), findsOneWidget);
  });

  testWidgets('without AI, the screen says it is matching words', (
    tester,
  ) async {
    final server = _MemoryServer(enabled: true, aiSearch: false)..total = 12;
    await tester.pumpWidget(_app(server, const MemoryScreen()));
    await _settle(tester);
    expect(find.textContaining('matching words'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('memory_example_cooking')));
    expect(find.text('“cooking”'), findsOneWidget);
  });

  testWidgets('forget one thing', (tester) async {
    final server = _MemoryServer(enabled: true)..total = 12;
    await tester.pumpWidget(_app(server, const MemoryScreen()));
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('memory_example_cooking')));
    await _tap(tester, find.byKey(const Key('memory_more_r1')));
    await _tap(tester, find.byKey(const Key('memory_forget')));
    expect(_calls(server), contains('DELETE /memory/items/r1'));
    expect(find.byKey(const Key('memory_result_r1')), findsNothing);
    expect(find.textContaining('Forgotten'), findsOneWidget);
  });

  testWidgets('choose what goes in, and turn it off', (tester) async {
    final server = _MemoryServer(enabled: true)..total = 12;
    await tester.pumpWidget(_app(server, const MemoryScreen()));
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('memory_settings')));
    await _tap(tester, find.byKey(const Key('memory_source_message')));
    expect(server.sources, contains('message'));
    await _tap(tester, find.byKey(const Key('memory_source_watched')));
    expect(server.sources, isNot(contains('watched')));
    await _tap(tester, find.byKey(const Key('memory_pause')));
    expect(server.paused, isTrue);
    await _tap(tester, find.byKey(const Key('memory_turn_off')));
    await _tap(tester, find.byKey(const Key('memory_confirm')));
    expect(server.enabled, isFalse);
    expect(find.byKey(const Key('memory_turn_on')), findsOneWidget);
  });

  testWidgets('delete everything empties and pauses it', (tester) async {
    final server = _MemoryServer(enabled: true)..total = 12;
    await tester.pumpWidget(_app(server, const MemoryScreen()));
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('memory_settings')));
    await _tap(tester, find.byKey(const Key('memory_forget_all')));
    await _tap(tester, find.byKey(const Key('memory_confirm')));
    expect(_calls(server), contains('DELETE /memory/items'));
    expect(server.paused, isTrue);
  });

  testWidgets('Search has a way into your memory', (tester) async {
    final server = _MemoryServer(enabled: true)..total = 12;
    await tester.pumpWidget(_app(server, const SearchScreen()));
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('search_memory')));
    expect(find.byType(MemoryScreen), findsOneWidget);
  });
}
