import 'package:fliq_mobile/core/models/video.dart';
import 'package:fliq_mobile/features/feed/video_preloader.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_server.dart';

FliqVideo video(String id, {bool photo = false}) {
  final json = videoJson(id);
  if (photo) json['postType'] = 'photo';
  return FliqVideo.fromJson(json);
}

void main() {
  test(
    'warms the upcoming videos, hands them over and lets go of the rest',
    () async {
      final opened = <String>[];
      final closed = <String>[];
      final preloader = VideoPreloader<String>(
        open: (v) async {
          opened.add(v.id);
          return 'player-${v.id}';
        },
        close: (p) async => closed.add(p),
      );

      preloader.warm([video('a'), video('b'), video('p', photo: true)]);
      expect(opened, ['a', 'b']); // photos need no player
      expect(await preloader.take('a'), 'player-a');
      expect(preloader.take('a'), isNull); // handed over once

      preloader.warm([video('b'), video('c')]);
      expect(opened, ['a', 'b', 'c']); // b isn't opened twice
      preloader.warm([video('d')]);
      await Future<void>.delayed(Duration.zero);
      expect(closed, containsAll(['player-b', 'player-c']));
      expect(preloader.held, ['d']);

      preloader.clear();
      await Future<void>.delayed(Duration.zero);
      expect(closed, contains('player-d'));
    },
  );
}
