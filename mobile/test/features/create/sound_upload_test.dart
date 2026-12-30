import 'dart:convert';
import 'dart:io';

import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/create/edit_commands.dart';
import 'package:fliq_mobile/features/create/edit_draft.dart';
import 'package:fliq_mobile/features/create/media_tools.dart';
import 'package:fliq_mobile/features/create/sound_picker.dart';
import 'package:fliq_mobile/features/create/sound_upload.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_media_tools.dart';
import '../../helpers/in_memory_token_storage.dart';

/// A server with sounds; [directOn] says whether Cloudflare R2 is set up.
class _Server {
  _Server({this.directOn = true});
  final bool directOn;
  final seen = <String>[];
  final bodies = <String, String>{};

  late final client = MockClient((r) async {
    seen.add('${r.method} ${r.url.host}${r.url.path}');
    bodies['${r.method} ${r.url.path}'] = r.body;
    http.Response json(Object body, [int status = 200]) =>
        http.Response(jsonEncode(body), status);
    if (r.url.host == 'r2.test') return http.Response('', 200);
    switch ('${r.method} ${r.url.path}') {
      case 'GET /api/sounds':
        final mine = r.url.queryParameters['mine'] == '1';
        return json({
          'sounds': [
            if (!mine)
              {
                'id': 's1',
                'title': 'Dragon Beat',
                'artist': 'Pema',
                'audioUrl': 'https://cdn.test/s1.mp3',
                'duration': 20,
              },
          ],
        });
      case 'POST /api/uploads/direct':
        if (!directOn) return json({'error': 'off'}, 404);
        return json({
          'uploadUrl': 'https://r2.test/put',
          'publicUrl': 'https://pub.test/sounds/u1/a.m4a',
        });
      case 'POST /api/sounds':
        return json({
          'sound': {
            'id': 'new1',
            'title': 'My Song',
            'artist': 'Alice',
            'audioUrl': 'https://pub.test/sounds/u1/a.m4a',
            'duration': 42,
          },
        }, 201);
    }
    return json({});
  });

  late final api = ApiClient(
    baseUrl: 'http://test/api',
    tokenStorage: InMemoryTokenStorage('tok'),
    client: client,
  );
}

Future<PickedSound?> _uploadThroughPicker(
  WidgetTester tester,
  _Server server, {
  required FakeMediaTools tools,
  required String from,
  int? pickLength,
  Offset dragBy = Offset.zero,
}) async {
  final song = File('${Directory.systemTemp.createTempSync().path}/My Song.mp3')
    ..writeAsBytesSync(List.filled(64, 3));
  PickedSound? result;
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<FliqApi>.value(value: FliqApi(server.api)),
        Provider<MediaTools>.value(value: tools),
        Provider<SoundSources>.value(
          value: SoundSources(
            pickAudioFile: (_) async => song.path,
            pickVideo: () async => song.path,
          ),
        ),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await pickSound(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  expect(find.text('Dragon Beat'), findsOneWidget);

  await tester.tap(find.byKey(Key(from)));
  await tester.pumpAndSettle();
  // Choose which part to keep, on the waveform.
  expect(find.text('Choose the part to use'), findsOneWidget);
  if (pickLength != null) {
    await tester.tap(find.byKey(Key('sound_length_$pickLength')));
    await tester.pump();
  }
  await tester.drag(find.byKey(const Key('sound_waveform')), dragBy);
  await tester.pump();
  await tester.tap(find.byKey(const Key('sound_trim_done')));
  await tester.pumpAndSettle();
  expect(find.text('Name your sound'), findsOneWidget);
  await tester.enterText(find.byKey(const Key('sound_name')), 'My Song');
  await tester.tap(find.byKey(const Key('sound_name_ok')));
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
  return result;
}

void main() {
  test('sound extract keeps only the first minute of audio as AAC', () {
    final a = soundExtractArgs('in.mp3', 'out.m4a');
    expect(a, containsAllInOrder(['-i', 'in.mp3', '-vn', '-t', '60.000']));
    expect(a, isNot(contains('-ss')));
    final part = soundExtractArgs('in.mp3', 'out.m4a', start: 30, seconds: 15);
    expect(part, containsAllInOrder(['-ss', '30.000', '-i', 'in.mp3']));
    expect(part, containsAllInOrder(['-t', '15.000']));
    // Never more than a minute.
    final long = soundExtractArgs('in.mp3', 'out.m4a', seconds: 300);
    expect(long, containsAllInOrder(['-t', '60.000']));
    expect(a, containsAllInOrder(['-c:a', 'aac']));
    expect(a.last, 'out.m4a');
  });

  testWidgets('uploads a song straight to R2 and picks it', (tester) async {
    final server = _Server();
    final tools = FakeMediaTools(seconds: 42);
    final sound = await _uploadThroughPicker(
      tester,
      server,
      tools: tools,
      from: 'sound_from_file',
    );

    // The waveform is read, then the whole 42 s song is kept.
    expect(tools.runs.first, contains('s16le'));
    expect(tools.runs.last, containsAllInOrder(['-vn', '-t', '42.000']));
    expect(tools.runs.last, isNot(contains('-ss')));
    expect(server.seen, contains('PUT r2.test/put'));
    final body = jsonDecode(server.bodies['POST /api/sounds']!) as Map;
    expect(body['title'], 'My Song');
    expect(body['duration'], 42);
    expect(body['audioUrl'], 'https://pub.test/sounds/u1/a.m4a');
    expect(sound?.id, 'new1');
    expect(find.text('Sound uploaded'), findsOneWidget);
  });

  testWidgets("uses a video's sound through the website when R2 is off", (
    tester,
  ) async {
    final server = _Server(directOn: false);
    final tools95 = FakeMediaTools(seconds: 95);
    final sound = await _uploadThroughPicker(
      tester,
      server,
      tools: tools95,
      from: 'sound_from_video',
      pickLength: 30,
      // Drag the 30 s window towards the end of the 95 s sound.
      dragBy: const Offset(400, 0),
    );
    final extract = tools95.runs.last;
    final ss = double.parse(extract[extract.indexOf('-ss') + 1]);
    expect(ss, greaterThan(10));
    expect(ss, lessThanOrEqualTo(65));
    expect(extract, containsAllInOrder(['-t', '30.000']));
    expect(server.seen, isNot(contains('PUT r2.test/put')));
    // Sent as a form with the file, as long as the chosen part.
    expect(server.bodies['POST /api/sounds'], contains('name="duration"'));
    expect(server.bodies['POST /api/sounds'], contains('30'));
    expect(sound?.id, 'new1');
  });

  testWidgets('My sounds shows only your uploads', (tester) async {
    final server = _Server();
    await tester.pumpWidget(
      Provider<FliqApi>.value(
        value: FliqApi(server.api),
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => pickSound(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sounds_mine')));
    await tester.pumpAndSettle();
    expect(server.seen.last, 'GET test/api/sounds');
    expect(find.text("You haven't uploaded a sound"), findsOneWidget);
  });
}
