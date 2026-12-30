import 'dart:convert';
import 'dart:io';

import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/data/uploads_api.dart';
import 'package:fliq_mobile/core/models/caption.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/create/edit_commands.dart';
import 'package:fliq_mobile/features/create/edit_draft.dart';
import 'package:fliq_mobile/features/create/editor_screen.dart';
import 'package:fliq_mobile/features/create/media_tools.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_media_tools.dart';
import '../../helpers/in_memory_token_storage.dart';

ApiClient _api({bool on = true}) => ApiClient(
  baseUrl: 'http://test/api',
  tokenStorage: InMemoryTokenStorage('tok'),
  client: MockClient((r) async {
    if (r.url.path == '/api/captions/transcribe') {
      if (!on) {
        return http.Response(
          jsonEncode({'error': "Auto captions aren't switched on yet"}),
          503,
        );
      }
      return http.Response(
        jsonEncode({
          'segments': [
            {'start': 0.2, 'end': 1.4, 'text': 'Hello from Thimphu'},
            {'start': 1.5, 'end': 2.8, 'text': 'welcome to my vlog'},
          ],
        }),
        200,
      );
    }
    return http.Response('{}', 200);
  }),
);

Future<EditDraft> _open(WidgetTester tester, ApiClient api) async {
  final tools = FakeMediaTools();
  final base = await tools.tempPath('mp4');
  File(base).writeAsBytesSync(List.filled(32, 0));
  final draft = EditDraft(basePath: base, baseSeconds: 6);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<MediaTools>.value(value: tools),
        Provider<FliqApi>.value(value: FliqApi(api)),
      ],
      child: MaterialApp(home: EditorScreen(draft: draft)),
    ),
  );
  await tester.pump();
  return draft;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}

void main() {
  test('captions follow a later trim', () {
    final d = EditDraft(basePath: 'b.mp4', baseSeconds: 10)
      ..captions = [
        CaptionSegment(start: 0, end: 1, text: 'cut off'),
        CaptionSegment(start: 2, end: 3, text: 'kept'),
      ]
      ..captionsFrom = 0
      ..trimStart = 1.5;
    final out = d.finalCaptions;
    expect(out.map((c) => c.text), ['kept']);
    expect(out.single.start, closeTo(0.5, 1e-9));
  });

  test('caption sound is small and mono', () {
    final d = EditDraft(basePath: 'b.mp4', baseSeconds: 4)..trimStart = 1;
    final a = captionAudioArgs(d, 'out.m4a');
    expect(a, containsAllInOrder(['-ss', '1.000', '-t', '3.000']));
    expect(a, containsAllInOrder(['-vn', '-ac', '1', '-ar', '16000']));
  });

  test('captions are sent with the post', () {
    final o = PostOptions(
      captions: [CaptionSegment(start: 0, end: 1.234, text: 'Hi')],
    );
    final sent = jsonDecode(o.fields['captions']!) as List;
    expect(sent.single, {'start': 0.0, 'end': 1.23, 'text': 'Hi'});
    expect(const PostOptions().fields.containsKey('captions'), isFalse);
  });

  test('bad caption data from the server is skipped', () {
    final list = CaptionSegment.listFrom([
      {'start': 0, 'end': 1, 'text': 'ok'},
      {'start': 2, 'end': 1, 'text': 'backwards'},
      {'start': 1, 'end': 2, 'text': '  '},
      'junk',
    ]);
    expect(list.map((c) => c.text), ['ok']);
    expect(captionAt(list, 0.5), 'ok');
    expect(captionAt(list, 1.5), isNull);
  });

  testWidgets('makes captions, fixes a word and removes a line', (
    tester,
  ) async {
    final d = await _open(tester, _api());
    await tester.ensureVisible(find.byKey(const Key('tool_captions')));
    await tester.tap(find.byKey(const Key('tool_captions')));
    await _settle(tester);

    expect(d.captions, hasLength(2));
    expect(find.text('Hello from Thimphu'), findsOneWidget);

    await tester.tap(find.byKey(const Key('caption_line_1')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('caption_edit')),
      'welcome to my FLIQ vlog',
    );
    await tester.tap(find.byKey(const Key('caption_save')));
    await tester.pumpAndSettle();
    expect(d.captions[1].text, 'welcome to my FLIQ vlog');

    await tester.tap(find.byKey(const Key('caption_delete_0')));
    await tester.pumpAndSettle();
    expect(d.captions.map((c) => c.text), ['welcome to my FLIQ vlog']);
  });

  testWidgets('says so when captions are not switched on', (tester) async {
    final d = await _open(tester, _api(on: false));
    await tester.ensureVisible(find.byKey(const Key('tool_captions')));
    await tester.tap(find.byKey(const Key('tool_captions')));
    await _settle(tester);
    expect(find.textContaining("aren't switched on"), findsOneWidget);
    expect(d.captions, isEmpty);
  });
}
