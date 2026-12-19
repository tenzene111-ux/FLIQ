import 'dart:async';

import 'package:fliq_mobile/core/networking/api_exception.dart';
import 'package:fliq_mobile/features/create/post_progress_chip.dart';
import 'package:fliq_mobile/features/create/post_queue.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  test(
    'runs a post in the background and reports progress, then done',
    () async {
      final queue = PostQueue(keepDoneFor: Duration.zero);
      final events = <PostEvent>[];
      queue.events.listen(events.add);
      final gate = Completer<void>();
      var cleaned = false;
      final job = queue.add(
        PostJob(
          run: (onProgress, onProcessing) async {
            onProgress(0.5);
            await gate.future;
            onProcessing();
            return 'published';
          },
          afterPost: () async => cleaned = true,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(job.phase, PostPhase.uploading);
      expect(job.progress, 0.5);
      expect(queue.isBusy, isTrue);

      gate.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(job.phase, PostPhase.done);
      expect(job.status, 'published');
      expect(cleaned, isTrue);
      expect(events.single.failed, isFalse);

      // Finished posts leave the chip by themselves.
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(queue.jobs, isEmpty);
    },
  );

  testWidgets('a failed post shows Retry on the chip and can be retried', (
    tester,
  ) async {
    final queue = PostQueue(keepDoneFor: Duration.zero);
    var tries = 0;
    var cleaned = 0;
    queue.add(
      PostJob(
        run: (onProgress, onProcessing) async {
          tries++;
          if (tries == 1) throw ApiException(500, 'Server is down.');
          return 'published';
        },
        afterPost: () async => cleaned++,
      ),
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<PostQueue>.value(
        value: queue,
        child: const MaterialApp(
          home: Scaffold(body: Center(child: PostProgressChips())),
        ),
      ),
    );
    await tester.pump();

    expect(find.text("Couldn't post"), findsOneWidget);
    expect(queue.jobs.single.error, 'Server is down.');
    expect(cleaned, 0);

    await tester.tap(find.byKey(const Key('post_chip_retry')));
    await tester.pump();
    expect(tries, 2);
    expect(find.text('Posted'), findsOneWidget);
    expect(cleaned, 1);

    await tester.pump(const Duration(milliseconds: 10));
    expect(find.byKey(const Key('post_chip')), findsNothing);
  });

  testWidgets('a failed post can be discarded', (tester) async {
    final queue = PostQueue();
    queue.add(PostJob(run: (_, _) async => throw StateError('offline')));
    await tester.pumpWidget(
      ChangeNotifierProvider<PostQueue>.value(
        value: queue,
        child: const MaterialApp(
          home: Scaffold(body: Center(child: PostProgressChips())),
        ),
      ),
    );
    await tester.pump();
    expect(find.text("Couldn't post"), findsOneWidget);
    await tester.tap(find.byKey(const Key('post_chip_dismiss')));
    await tester.pump();
    expect(queue.jobs, isEmpty);
  });
}
