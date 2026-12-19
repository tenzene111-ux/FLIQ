import 'dart:io';

import 'package:fliq_mobile/features/create/edit_commands.dart';
import 'package:fliq_mobile/features/create/editor_screen.dart';
import 'package:fliq_mobile/features/create/media_tools.dart';
import 'package:fliq_mobile/features/create/templates.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_media_tools.dart';

void main() {
  test('template lengths account for transitions', () {
    final recap = videoTemplates.firstWhere((t) => t.id == 'recap');
    expect(recap.seconds, closeTo(6 * 1.2 - 5 * 0.4, 1e-9));
    final glitch = videoTemplates.firstWhere((t) => t.id == 'glitch');
    expect(glitch.seconds, closeTo(8 * 0.7, 1e-9));
  });

  test('a photo becomes a slow-zoom clip', () {
    final a = photoClipArgs('p.jpg', 'out.mp4', 2);
    final g = a[a.indexOf('-filter_complex') + 1];
    expect(g, contains('zoompan='));
    expect(g, contains('d=60:s=1080x1920:fps=30'));
    expect(a, contains('-an'));
  });

  testWidgets('a photo and a video fill a template and open the editor', (
    tester,
  ) async {
    final tools = FakeMediaTools(seconds: 5);
    final dir = Directory.systemTemp.createTempSync('tpl');
    final photo = File('${dir.path}/beach.jpg')..writeAsBytesSync([1, 2]);
    final clip = File('${dir.path}/hike.mp4')..writeAsBytesSync([3, 4]);
    int? askedFor;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<MediaTools>.value(value: tools),
          Provider<PickMedia>.value(
            value: (limit) async {
              askedFor = limit;
              return [XFile(photo.path), XFile(clip.path)];
            },
          ),
        ],
        child: const MaterialApp(home: TemplatesScreen()),
      ),
    );
    await tester.tap(find.byKey(const Key('template_recap')));
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();

    expect(askedFor, 6);
    // The photo was turned into a clip once, then everything was joined.
    expect(
      tools.runs.where((r) => r.join(' ').contains('zoompan')),
      hasLength(1),
    );
    final join = tools.runs.last.join(' ');
    expect(join, contains('xfade=transition=zoomin'));
    // 6 clips, plus silence for the 3 photo clips (photos have no sound).
    expect('-i '.allMatches(join).length, 9);
    expect('anullsrc'.allMatches(join).length, 3);
    expect(find.byType(EditorScreen), findsOneWidget);
    expect(find.byKey(const Key('tool_clips')), findsOneWidget);
    expect(find.text('Recap ✨'), findsOneWidget);
  });
}
