import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/create/edit_commands.dart';
import 'package:fliq_mobile/features/create/edit_draft.dart';
import 'package:fliq_mobile/features/create/editor_screen.dart';
import 'package:fliq_mobile/features/create/media_tools.dart';
import 'package:fliq_mobile/features/create/smart_tools.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_media_tools.dart';
import '../../helpers/in_memory_token_storage.dart';

/// Quiet hum with a loud click every [every] seconds.
Int16List _clicks(double seconds, double every, {int rate = 8000}) {
  final out = Int16List((seconds * rate).round());
  for (var i = 0; i < out.length; i++) {
    final t = i / rate;
    final inClick = (t % every) < 0.04;
    out[i] = (math.sin(2 * math.pi * 220 * t) * (inClick ? 20000 : 800))
        .round();
  }
  return out;
}

class _FakeSegmenter implements Segmenter {
  final masked = <String>[];
  @override
  Future<bool> mask(String imagePath, String maskPath) async {
    masked.add(imagePath);
    File(maskPath).writeAsBytesSync([1, 2, 3]);
    return true;
  }

  @override
  Future<void> close() async {}
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  test('finds the beats of steady clicks', () {
    final beats = detectBeats(_clicks(6, 0.5), 8000);
    expect(beats.length, inInclusiveRange(10, 12));
    for (var i = 1; i < beats.length; i++) {
      expect(beats[i] - beats[i - 1], closeTo(0.5, 0.05));
    }
    expect(detectBeats(Int16List(8000), 8000), isEmpty);
  });

  test('beat sync moves clip ends onto beats', () {
    final beats = [for (var i = 1; i <= 20; i++) i * 0.5];
    final clips = [
      RecordedClip(path: 'a', seconds: 1.8),
      RecordedClip(path: 'b', seconds: 3, speed: 2),
      RecordedClip(path: 'c', seconds: 2),
    ];
    final out = beatSyncClips(clips, beats);
    expect(out[0].finalSeconds, closeTo(1.5, 1e-9));
    expect(out[0].finalSeconds + out[1].finalSeconds, closeTo(3.0, 1e-9));
    expect(out[2].cutEnd, 2); // the last clip keeps its length
  });

  test('green screen and frame commands', () {
    final photo = greenScreenArgs(
      video: 'v.mp4',
      maskPattern: 'm%05d.png',
      maskFps: 15,
      out: 'o.mp4',
      videoCodec: 'mpeg4',
      photo: 'p.jpg',
    );
    final g = photo[photo.indexOf('-filter_complex') + 1];
    expect(g, contains('alphamerge'));
    expect(g, contains('[2:v]'));
    expect(g, isNot(contains('split')));
    final blur = greenScreenArgs(
      video: 'v.mp4',
      maskPattern: 'm%05d.png',
      maskFps: 15,
      out: 'o.mp4',
      videoCodec: 'mpeg4',
      width: 1080,
      height: 1920,
    );
    final gb = blur[blur.indexOf('-filter_complex') + 1];
    expect(gb, contains('boxblur=20:2'));
    expect(gb, contains('scale=1080:1920'));
    expect(blur, contains('-q:v'));
    expect(
      maskFramesArgs('v.mp4', 'f%05d.jpg'),
      contains('fps=15,scale=270:480'),
    );
    expect(pcmArgs('s.mp3', 's.pcm'), containsAllInOrder(['-f', 's16le']));
    expect(maskPixels([0, 1, 0.5]), [
      0,
      0,
      0,
      255,
      255,
      255,
      255,
      255,
      128,
      128,
      128,
      255,
    ]);
  });

  test('read-aloud text is mixed in from its start; HD makes 1080p', () {
    final d = EditDraft(basePath: 'b.mp4', baseSeconds: 8)..hd = true;
    d.texts.add(TextLayer(id: 't0', text: 'Hi', start: 2, ttsPath: 'v.mp3'));
    final a = exportArgs(d, 'o.mp4');
    final g = a[a.indexOf('-filter_complex') + 1];
    expect(a, containsAllInOrder(['-i', 'v.mp3']));
    expect(g, contains('adelay=2000|2000'));
    expect(g, contains('amix=inputs=2'));
    expect(g, contains('scale=1080:1920'));
    expect(a, containsAllInOrder(['-q:v', '2']));
    expect(
      exportArgs(d, 'o.mp4', videoCodec: 'h264_mediacodec'),
      containsAllInOrder(['-b:v', '12M']),
    );
    final join = joinArgs(
      [RecordedClip(path: 'c', seconds: 2)],
      'j.mp4',
      hd: true,
    );
    expect(
      join[join.indexOf('-filter_complex') + 1],
      contains('scale=1080:1920'),
    );
  });

  testWidgets('read aloud adds a timed text with its voice', (tester) async {
    String? sent;
    final api = ApiClient(
      baseUrl: 'http://test/api',
      tokenStorage: InMemoryTokenStorage('tok'),
      client: MockClient((r) async {
        if (r.url.path == '/api/tts') {
          sent = r.body;
          return http.Response(
            jsonEncode({
              'audio': base64Encode([1, 2, 3]),
              'format': 'mp3',
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
    );
    final tools = FakeMediaTools(seconds: 2);
    final base = await tools.tempPath('mp4');
    File(base).writeAsBytesSync(List.filled(32, 0));
    final d = EditDraft(basePath: base, baseSeconds: 6);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<MediaTools>.value(value: tools),
          Provider<FliqApi>.value(value: FliqApi(api)),
        ],
        child: MaterialApp(home: EditorScreen(draft: d)),
      ),
    );
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('tool_tts')));
    await tester.tap(find.byKey(const Key('tool_tts')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('tts_text')), 'Welcome!');
    await tester.tap(find.byKey(const Key('tts_voice_echo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tts_add')));
    await _settle(tester);
    expect(jsonDecode(sent!), {'text': 'Welcome!', 'voice': 'echo'});
    final t = d.texts.single;
    expect(t.text, 'Welcome!');
    expect(t.ttsVoice, 'echo');
    expect(File(t.ttsPath!).readAsBytesSync(), [1, 2, 3]);
    expect(t.end, closeTo(2.3, 1e-9));
  });

  testWidgets('green screen swaps the video for one with a new background', (
    tester,
  ) async {
    final tools = FakeMediaTools();
    final seg = _FakeSegmenter();
    final base = await tools.tempPath('mp4');
    File(base).writeAsBytesSync(List.filled(32, 0));
    final d = EditDraft(basePath: base, baseSeconds: 6)
      ..clips = [RecordedClip(path: base, seconds: 6)];
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<MediaTools>.value(value: tools),
          Provider<Segmenter Function()>.value(value: () => seg),
          Provider<PickPhoto>.value(value: () async => '/tmp/bg.jpg'),
        ],
        child: MaterialApp(home: EditorScreen(draft: d)),
      ),
    );
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('tool_greenscreen')));
    await tester.tap(find.byKey(const Key('tool_greenscreen')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('greenscreen_photo')));
    await _settle(tester);
    expect(seg.masked, hasLength(1));
    final last = tools.runs.last.join(' ');
    expect(last, contains('alphamerge'));
    expect(last, contains('/tmp/bg.jpg'));
    expect(d.basePath, tools.runs.last.last);
    expect(d.clips, isEmpty);
  });
}
