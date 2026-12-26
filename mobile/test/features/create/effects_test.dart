import 'dart:io';

import 'package:fliq_mobile/features/create/edit_commands.dart';
import 'package:fliq_mobile/features/create/edit_draft.dart';
import 'package:fliq_mobile/features/create/editor_screen.dart';
import 'package:fliq_mobile/features/create/effects.dart';
import 'package:fliq_mobile/features/create/media_tools.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_media_tools.dart';

String _graph(List<String> a) => a[a.indexOf('-filter_complex') + 1];

void main() {
  test('beauty, filter and effect run in order before text', () {
    final d = EditDraft(basePath: 'b.mp4', baseSeconds: 4)
      ..beauty = 2
      ..filterId = 'bw'
      ..effectId = 'vhs';
    final g = _graph(exportArgs(d, 'out.mp4', overlayPng: 'ov.png'));
    final beauty = g.indexOf('bilateral=sigmaS=7');
    final filter = g.indexOf('[bv]');
    final effect = g.indexOf('rgbashift');
    final overlay = g.indexOf('overlay=0:0');
    expect(beauty, greaterThanOrEqualTo(0));
    expect(filter, greaterThan(beauty));
    expect(effect, greaterThan(filter));
    expect(overlay, greaterThan(effect));
    expect(g, contains('[ev2][1:v]overlay'));
  });

  test('every effect gives a graph with its own labels', () {
    for (final e in videoEffects.skip(1)) {
      final g = e.graph('[in]', '[out]')!;
      expect(g, startsWith('[in]'));
      expect(g, endsWith('[out]'));
    }
    expect(videoEffectById('none').graph('[a]', '[b]'), isNull);
    expect(beautyFilter(0), isNull);
  });

  test('the preview is small, silent and short', () {
    final d = EditDraft(basePath: 'b.mp4', baseSeconds: 10)
      ..trimStart = 2
      ..effectId = 'mirror';
    final a = looksPreviewArgs(d, 'p.mp4');
    expect(a, containsAllInOrder(['-ss', '2.000', '-t', '3.000']));
    expect(a, contains('-an'));
    expect(_graph(a), contains('scale=360:640'));
    expect(_graph(a), contains('hstack'));
  });

  testWidgets('pick an effect and beauty, then preview', (tester) async {
    final tools = FakeMediaTools();
    final base = await tools.tempPath('mp4');
    File(base).writeAsBytesSync(List.filled(16, 0));
    final d = EditDraft(basePath: base, baseSeconds: 5);
    await tester.pumpWidget(
      Provider<MediaTools>.value(
        value: tools,
        child: MaterialApp(home: EditorScreen(draft: d)),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const Key('tool_effects')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('effect_dream')));
    await tester.pumpAndSettle();
    final slider = tester.getRect(find.byKey(const Key('beauty_level')));
    await tester.tapAt(Offset(slider.right - 30, slider.center.dy));
    await tester.pumpAndSettle();
    expect(d.effectId, 'dream');
    expect(d.beauty, 3);

    await tester.tap(find.byKey(const Key('effects_preview')));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tools.runs.last.join(' '), contains('scale=360:640'));
    expect(find.byKey(const Key('effects_preview_dialog')), findsOneWidget);
  });
}
