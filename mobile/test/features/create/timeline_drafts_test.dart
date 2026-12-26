import 'dart:convert';
import 'dart:io';

import 'package:fliq_mobile/core/models/caption.dart';
import 'package:fliq_mobile/features/create/draft_json.dart';
import 'package:fliq_mobile/features/create/drafts.dart';
import 'package:fliq_mobile/features/create/drafts_screen.dart';
import 'package:fliq_mobile/features/create/edit_commands.dart';
import 'package:fliq_mobile/features/create/edit_draft.dart';
import 'package:fliq_mobile/features/create/editor_screen.dart';
import 'package:fliq_mobile/features/create/media_tools.dart';
import 'package:fliq_mobile/features/create/timeline_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_media_tools.dart';

EditDraft _full(String base) {
  final d =
      EditDraft(
          basePath: base,
          baseSeconds: 8,
          sound: const PickedSound(
            id: 's1',
            title: 'Song',
            artist: 'Me',
            audioUrl: 'https://x/a.m4a',
          ),
        )
        ..clips = [
          RecordedClip(path: base, seconds: 8, speed: 2, mirrored: true),
        ]
        ..transition = 'fade'
        ..filterId = 'bw'
        ..effectId = 'vhs'
        ..beauty = 2
        ..trimStart = 1
        ..trimEnd = 7
        ..voiceEffect = 'robot'
        ..captions = [CaptionSegment(start: 0, end: 1, text: 'Hi')]
        ..captionsFrom = 1;
  d.texts.add(
    TextLayer(
      id: 't0',
      text: 'Hello',
      color: const Color(0xFFEC4899),
      start: 1,
      end: 3,
    ),
  );
  d.stickers.add(StickerLayer(id: 's1', emoji: '🔥', start: 2));
  return d;
}

void main() {
  test('a draft survives JSON exactly', () {
    final d = _full('/b.mp4');
    final a = jsonEncode(draftToJson(d));
    final back = draftFromJson(Map<String, Object?>.from(jsonDecode(a) as Map));
    expect(jsonEncode(draftToJson(back)), a);
    expect(back.texts.single.end, 3);
    expect(back.stickers.single.end, isNull);
    expect(back.clips.single.mirrored, isTrue);
    expect(back.sound!.id, 's1');
  });

  test('history undoes and redoes, and a new change clears redo', () {
    final h = DraftHistory('a');
    expect(h.canUndo, isFalse);
    expect(h.record('a'), isFalse);
    h
      ..record('b')
      ..record('c');
    expect(h.undo(), 'b');
    expect(h.undo(), 'a');
    expect(h.undo(), isNull);
    expect(h.redo(), 'b');
    h.record('x');
    expect(h.canRedo, isFalse);
    expect(h.undo(), 'b');
  });

  test('layers are grouped by time and shown only then', () {
    final d = _full('/b.mp4');
    d.texts.add(TextLayer(id: 't9', text: 'Same time', start: 1, end: 3));
    d.stickers.add(StickerLayer(id: 's9', emoji: '✨'));
    final groups = overlayGroups(d);
    expect(groups, hasLength(3));
    final args = exportArgs(
      d,
      'o.mp4',
      overlays: [
        for (final (i, g) in groups.indexed)
          TimedOverlay('g$i.png', start: g.start, end: g.end),
      ],
    );
    final graph = args[args.indexOf('-filter_complex') + 1];
    expect(graph, contains(r"enable=between(t\,1.000\,3.000)"));
    expect(graph, contains(r"enable=gte(t\,2.000)"));
    expect(graph, contains('[ovf]scale=1080:1920,setsar=1[hdv]'));
    expect(d.texts.first.showsAt(2), isTrue);
    expect(d.texts.first.showsAt(3), isFalse);
  });

  test('drafts are saved with their files and loaded back', () async {
    final root = Directory.systemTemp.createTempSync('drafts');
    final media = Directory.systemTemp.createTempSync('media');
    final base = '${media.path}/base.mp4';
    File(base).writeAsBytesSync(List.filled(64, 1));
    final store = FileDraftStore(() async => root);
    final d = _full(base);
    final id = await store.save(
      d,
      makeCover: (p) => File(p).writeAsBytes([1, 2, 3]),
    );
    final listed = await store.list();
    expect(listed.single.id, id);
    expect(listed.single.coverPath, isNotNull);
    expect(listed.single.seconds, 6);
    final back = (await store.load(id))!;
    expect(back.basePath, startsWith('${root.path}/fliq-drafts/$id/'));
    expect(File(back.basePath).existsSync(), isTrue);
    expect(back.clips.single.path, isNot(base));
    // Saving again keeps the same files.
    await store.save(back, id: id);
    expect((await store.load(id))!.basePath, back.basePath);
    await store.delete(id);
    expect(await store.list(), isEmpty);
  });

  testWidgets('timeline sets when a layer shows and copies it', (tester) async {
    final d = _full('/b.mp4');
    await tester.pumpWidget(MaterialApp(home: TimelineScreen(draft: d)));
    expect(find.byKey(const Key('timeline_row_t0')), findsOneWidget);
    final bar = tester.getRect(find.byKey(const Key('timeline_range_s1')));
    // Drag the start handle (at 2 s of 6) back to the beginning.
    await tester.dragFrom(
      Offset(bar.left + 24 + (bar.width - 48) * 2 / 6, bar.center.dy),
      Offset(-bar.width, 0),
    );
    await tester.pumpAndSettle();
    expect(d.stickers.single.start, 0);
    await tester.tap(find.byKey(const Key('timeline_copy_t0')));
    await tester.pumpAndSettle();
    expect(d.texts, hasLength(2));
    expect(d.texts.last.start, 3);
    await tester.tap(find.byKey(const Key('timeline_delete_t0')));
    await tester.pumpAndSettle();
    expect(d.texts, hasLength(1));
  });

  testWidgets('undo and redo a sticker, save a draft, open it from Drafts', (
    tester,
  ) async {
    final tools = FakeMediaTools();
    final root = Directory.systemTemp.createTempSync('drafts');
    final store = FileDraftStore(() async => root);
    final base = await tools.tempPath('mp4');
    File(base).writeAsBytesSync(List.filled(16, 0));
    final d = EditDraft(basePath: base, baseSeconds: 5);
    Widget app(Widget home) => MultiProvider(
      providers: [
        Provider<MediaTools>.value(value: tools),
        Provider<DraftStore>.value(value: store),
      ],
      child: MaterialApp(home: home),
    );
    await tester.pumpWidget(app(EditorScreen(draft: d)));
    await tester.pump();

    await tester.tap(find.byKey(const Key('tool_stickers')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sticker_🔥')));
    await tester.pumpAndSettle();
    expect(d.stickers, hasLength(1));
    expect(find.byKey(const Key('tool_timeline')), findsOneWidget);

    await tester.tap(find.byKey(const Key('editor_undo')));
    await tester.pumpAndSettle();
    expect(d.stickers, isEmpty);
    await tester.tap(find.byKey(const Key('editor_redo')));
    await tester.pumpAndSettle();
    expect(d.stickers.single.emoji, '🔥');

    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('editor_save_draft')));
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pump();
    expect(find.byKey(const Key('draft_saved')), findsOneWidget);

    await tester.runAsync(() async {
      await tester.pumpWidget(app(const DraftsScreen()));
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        await tester.pump();
      }
    });
    await tester.pump();
    final id = (await tester.runAsync(store.list))!.single.id;
    expect(find.byKey(Key('draft_$id')), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(Key('draft_$id')));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(find.byType(EditorScreen), findsOneWidget);
  });
}
