import 'dart:io';

import 'package:fliq_mobile/features/create/edit_commands.dart';
import 'package:fliq_mobile/features/create/edit_draft.dart';
import 'package:fliq_mobile/features/create/editor_screen.dart';
import 'package:fliq_mobile/features/create/media_tools.dart';
import 'package:fliq_mobile/features/create/voice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_media_tools.dart';

class _FakeRecorder implements VoiceRecorder {
  _FakeRecorder({this.allowed = true});
  final bool allowed;
  String? path;
  bool disposed = false;

  @override
  Future<bool> start(String path) async {
    if (!allowed) return false;
    this.path = path;
    return true;
  }

  @override
  Future<String?> stop() async {
    File(path!).writeAsBytesSync(List.filled(256, 1));
    return path;
  }

  @override
  Future<void> dispose() async => disposed = true;
}

Future<EditDraft> _openEditor(
  WidgetTester tester,
  _FakeRecorder recorder,
) async {
  final tools = FakeMediaTools();
  final base = await tools.tempPath('mp4');
  File(base).writeAsBytesSync(List.filled(64, 0));
  final draft = EditDraft(basePath: base, baseSeconds: 6);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<MediaTools>.value(value: tools),
        Provider<VoiceRecorder Function()>.value(value: () => recorder),
      ],
      child: MaterialApp(home: EditorScreen(draft: draft)),
    ),
  );
  await tester.pump();
  return draft;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  test('voice-over and effect are mixed into the finished video', () {
    final d = EditDraft(basePath: 'base.mp4', baseSeconds: 5)
      ..voicePath = 'voice.m4a'
      ..voiceVolume = 0.7
      ..soundPath = 'song.mp3'
      ..voiceEffect = 'chipmunk';
    final graph = exportArgs(
      d,
      'out.mp4',
    )[exportArgs(d, 'out.mp4').indexOf('-filter_complex') + 1];
    expect(exportArgs(d, 'out.mp4'), containsAllInOrder(['-i', 'voice.m4a']));
    expect(graph, contains('[1:a]atrim=0:5.000'));
    expect(graph, contains('asetrate=59535'));
    expect(graph, contains('volume=0.700[av]'));
    expect(graph, contains('[a0][av][a1]amix=inputs=3'));
    // The added song keeps its own sound (no effect).
    expect(RegExp(r'\[2:a\][^;]*asetrate').hasMatch(graph), isFalse);
  });

  test('no voice and no effect keeps the plain mix', () {
    final d = EditDraft(basePath: 'base.mp4', baseSeconds: 5);
    final args = exportArgs(d, 'out.mp4');
    final graph = args[args.indexOf('-filter_complex') + 1];
    expect(graph, contains('[a0]anull[a]'));
    expect(graph, isNot(contains('asetrate')));
  });

  testWidgets('records a voice-over and picks a voice effect', (tester) async {
    final recorder = _FakeRecorder();
    final d = await _openEditor(tester, recorder);

    await tester.tap(find.byKey(const Key('tool_voice')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('voice_record')));
    await _settle(tester);
    expect(find.byKey(const Key('voice_stop')), findsOneWidget);

    await tester.tap(find.byKey(const Key('voice_stop')));
    await _settle(tester);
    expect(find.byKey(const Key('voice_stop')), findsNothing);
    expect(d.voicePath, recorder.path);
    expect(recorder.disposed, isTrue);

    await tester.tap(find.byKey(const Key('tool_voice')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('voice_remove')), findsOneWidget);
    await tester.tap(find.byKey(const Key('voice_fx_robot')));
    await tester.pumpAndSettle();
    expect(d.voiceEffect, 'robot');
  });

  testWidgets('explains when the microphone is not allowed', (tester) async {
    final d = await _openEditor(tester, _FakeRecorder(allowed: false));
    await tester.tap(find.byKey(const Key('tool_voice')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('voice_record')));
    await _settle(tester);
    expect(find.textContaining('Allow the microphone'), findsOneWidget);
    expect(d.voicePath, isNull);
  });
}
