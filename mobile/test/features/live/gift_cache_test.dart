import 'dart:io';

import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/models/live.dart';
import 'package:fliq_mobile/features/live/gift_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Api extends Fake implements FliqApi {
  _Api(this.urls);
  List<String?> urls;

  @override
  Future<List<GiftItem>> gifts() async => [
    for (final u in urls)
      GiftItem(
        id: 'g',
        name: 'Druk',
        emoji: '🐉',
        coinCost: 1,
        animationUrl: u,
      ),
  ];
}

void main() {
  test(
    'gift videos are saved once, and old or broken ones are not kept',
    () async {
      final dir = await Directory.systemTemp.createTemp('gifts');
      addTearDown(() => dir.delete(recursive: true));
      final asked = <String>[];
      GiftCache cache() => GiftCache(
        folder: () async => dir,
        client: () => MockClient((r) async {
          asked.add(r.url.pathSegments.last);
          return r.url.path.contains('bad')
              ? http.Response('no', 500)
              : http.Response('video', 200);
        }),
      );
      const druk = 'https://x.test/a/druk.mp4';
      final first = cache();
      expect(first.file(druk), isNull);
      await first.warmUp(
        _Api([
          druk,
          'https://x.test/a/bad.mp4',
          'https://x.test/a/rose.json',
          null,
        ]),
      );
      expect(first.file(druk)!.readAsStringSync(), 'video');
      expect(first.file('https://x.test/a/bad.mp4'), isNull);
      expect(asked, ['druk.mp4', 'bad.mp4']);

      // The next time the app opens, it's still there.
      final second = cache();
      await second.warmUp(_Api([druk]));
      expect(second.file(druk), isNotNull);
      expect(asked, ['druk.mp4', 'bad.mp4']);

      // Replaced in Admin: the old file goes.
      await cache().warmUp(_Api(['https://x.test/a/new.mp4']));
      expect(dir.listSync().map((f) => f.uri.pathSegments.last), ['new.mp4']);
    },
  );
}
