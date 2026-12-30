import 'dart:convert';
import 'dart:io';

import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/create/camera_screen.dart';
import 'package:fliq_mobile/features/create/draft_json.dart';
import 'package:fliq_mobile/features/create/edit_draft.dart';
import 'package:fliq_mobile/features/create/editor_screen.dart';
import 'package:fliq_mobile/features/create/media_tools.dart';
import 'package:fliq_mobile/features/create/sound_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_media_tools.dart';
import '../../helpers/in_memory_token_storage.dart';

const _beat = PickedSound(
  id: 's1',
  title: 'Dragon Beat',
  artist: 'Pema',
  audioUrl: 'https://cdn.test/s1.m4a',
  seconds: 40,
);

/// A sound library with Favorites.
class _Library {
  final seen = <String>[];
  final saved = <String>{};

  late final api = FliqApi(
    ApiClient(
      baseUrl: 'http://test/api',
      tokenStorage: InMemoryTokenStorage('tok'),
      client: MockClient((r) async {
        final q = r.url.query.isEmpty ? '' : '?${r.url.query}';
        seen.add('${r.method} ${r.url.path}$q');
        http.Response json(Object body) => http.Response(jsonEncode(body), 200);
        final save = RegExp(r'^/api/sounds/(\w+)/save$').firstMatch(r.url.path);
        if (save != null) {
          if (r.method == 'POST') {
            saved.add(save[1]!);
          } else {
            saved.remove(save[1]!);
          }
          return json({'isSaved': r.method == 'POST'});
        }
        if (r.url.path == '/api/sounds') {
          final onlySaved = r.url.queryParameters['saved'] == '1';
          final all = [
            {
              'id': 's1',
              'title': 'Dragon Beat',
              'artist': 'Pema',
              'audioUrl': 'https://cdn.test/s1.m4a',
              'duration': 40,
              'videoCount': 12,
              'trending': true,
            },
            {
              'id': 's2',
              'title': 'Old Song',
              'artist': 'Karma',
              'audioUrl': 'https://cdn.test/s2.m4a',
              'duration': 65,
              'videoCount': 1,
            },
          ];
          return json({
            'sounds': [
              for (final s in all)
                if (!onlySaved || saved.contains(s['id']))
                  {...s, 'isSaved': saved.contains(s['id'])},
            ],
          });
        }
        return json({});
      }),
    ),
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  testWidgets('sound picker: trending, video counts, Favorites', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final lib = _Library();
    await tester.pumpWidget(
      Provider<FliqApi>.value(
        value: lib.api,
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

    // From the phone, as well as the library.
    expect(find.text('Music on phone'), findsOneWidget);
    expect(find.text("A video's sound"), findsOneWidget);
    expect(find.text('Pema · 0:40 · 12 videos'), findsOneWidget);
    expect(find.byIcon(Icons.local_fire_department), findsOneWidget);

    // Nothing saved yet.
    await tester.tap(find.byKey(const Key('sounds_saved')));
    await tester.pumpAndSettle();
    expect(lib.seen.last, 'GET /api/sounds?saved=1');
    expect(find.text('No Favorites yet'), findsOneWidget);

    // Save one from Discover; it shows in Favorites.
    await tester.tap(find.byKey(const Key('sounds_all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('save_sound_s2')));
    await tester.pumpAndSettle();
    expect(lib.seen.last, 'POST /api/sounds/s2/save');
    expect(find.byIcon(Icons.bookmark), findsOneWidget);
    await tester.tap(find.byKey(const Key('sounds_saved')));
    await tester.pumpAndSettle();
    expect(find.text('Old Song'), findsOneWidget);
    expect(find.text('Dragon Beat'), findsNothing);

    // Unsave it there.
    await tester.tap(find.byKey(const Key('save_sound_s2')));
    await tester.pumpAndSettle();
    expect(lib.seen.last, 'DELETE /api/sounds/s2/save');
    expect(find.text('Old Song'), findsNothing);

    // Search asks the server.
    await tester.tap(find.byKey(const Key('sounds_all')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('sound_search')), 'drag');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(lib.seen.last, 'GET /api/sounds?q=drag');
    expect(find.text('Dragon Beat'), findsOneWidget);
    expect(find.text('Old Song'), findsNothing);
  });

  testWidgets('camera: with a sound the mic is off, so it is not heard twice', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(home: CameraScreen(sound: _beat)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Dragon Beat · Pema'), findsOneWidget);
    expect(find.byKey(const Key('sound_adjust')), findsOneWidget);
    expect(find.text('Mic off'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tool_mic')));
    await tester.pump();
    expect(find.text('Mic on'), findsOneWidget);
    expect(find.textContaining('Use headphones'), findsOneWidget);
  });

  testWidgets('camera without a sound has no mic switch', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MaterialApp(home: CameraScreen()));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tool_mic')), findsNothing);
    expect(find.byKey(const Key('sound_adjust')), findsNothing);
  });

  testWidgets('editor sound mix: presets, fades, choose the part', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final tools = FakeMediaTools(seconds: 40);
    final base = await tools.tempPath('mp4');
    File(base).writeAsBytesSync(List.filled(32, 0));
    final d = EditDraft(basePath: base, baseSeconds: 8, sound: _beat)
      ..trimStart = 1
      ..originalVolume = 0.5;
    await tester.pumpWidget(
      Provider<MediaTools>.value(
        value: tools,
        child: MaterialApp(home: EditorScreen(draft: d)),
      ),
    );
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('tool_volume')));
    await tester.tap(find.byKey(const Key('tool_volume')));
    await tester.pumpAndSettle();
    expect(find.text('Added sound · Dragon Beat'), findsOneWidget);

    await tester.tap(find.byKey(const Key('sound_mix_music')));
    await tester.pump();
    expect(d.originalVolume, 0);
    expect(d.soundVolume, 1);
    await tester.tap(find.byKey(const Key('sound_mix_voice')));
    await tester.pump();
    expect(d.originalVolume, 1);
    expect(d.soundVolume, 0.3);

    await tester.tap(find.byKey(const Key('sound_fade_in')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('sound_fade_out')));
    await tester.pump();
    expect(d.soundFadeIn, isTrue);
    expect(d.soundFadeOut, isTrue);

    // Choose the part: the sound is fetched, then its window is picked.
    await tester.ensureVisible(find.byKey(const Key('sound_adjust')));
    await tester.tap(find.byKey(const Key('sound_adjust')));
    await _settle(tester);
    await tester.pumpAndSettle();
    expect(tools.downloads, ['https://cdn.test/s1.m4a']);
    expect(find.text('Adjust sound'), findsOneWidget);
    final width = tester.getSize(find.byKey(const Key('sound_waveform'))).width;
    await tester.drag(
      find.byKey(const Key('sound_waveform')),
      Offset(width / 2, 0),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('sound_trim_done')));
    await tester.pumpAndSettle();
    // About 20 s into the 40 s sound, at the trimmed video's first moment.
    expect(d.soundOffset, inInclusiveRange(17, 20.01));
    expect(d.soundStart, closeTo(d.soundOffset - 1, 1e-9));
  });

  test('drafts keep the chosen part and fades', () {
    final d = EditDraft(basePath: 'b.mp4', baseSeconds: 9, sound: _beat)
      ..soundStart = 12.5
      ..soundFadeIn = true;
    final back = EditDraft(basePath: 'b.mp4', baseSeconds: 9);
    applyDraftJson(back, draftToJson(d));
    expect(back.soundStart, 12.5);
    expect(back.soundFadeIn, isTrue);
    expect(back.soundFadeOut, isFalse);
  });
}
