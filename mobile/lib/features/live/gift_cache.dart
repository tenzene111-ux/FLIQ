import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../core/data/fliq_api.dart';
import 'gift_video.dart';

/// Keeps gift videos on the phone, so a gift plays the moment it arrives
/// instead of loading first. They are fetched once, one at a time, when
/// someone opens a LIVE; a gift that isn't here yet plays from the internet.
class GiftCache {
  GiftCache({Future<Directory> Function()? folder, http.Client Function()? client})
    : _folder = folder ?? _defaultFolder,
      _client = client ?? http.Client.new;

  static GiftCache instance = GiftCache();

  final Future<Directory> Function() _folder;
  final http.Client Function() _client;

  /// Video address to the file holding it.
  final Map<String, File> _ready = {};
  Future<void>? _running;

  static Future<Directory> _defaultFolder() async =>
      Directory('${(await getTemporaryDirectory()).path}/gifts');

  /// The gift's file, or null while it isn't on the phone.
  File? file(String url) {
    final f = _ready[url];
    return f != null && f.existsSync() ? f : null;
  }

  /// Fetches every gift video in the gift menu that isn't here yet, cheapest
  /// first, and removes the ones no longer in it.
  Future<void> warmUp(FliqApi api) =>
      _running ??= _warmUp(api).whenComplete(() => _running = null);

  Future<void> _warmUp(FliqApi api) async {
    http.Client? client;
    try {
      final gifts = [...await api.gifts()]
        ..sort((a, b) => a.coinCost.compareTo(b.coinCost));
      final urls = {
        for (final g in gifts)
          if (isGiftVideo(g.animationUrl)) g.animationUrl!,
      };
      final dir = await (await _folder()).create(recursive: true);
      final keep = {for (final u in urls) _name(u)};
      await for (final old in dir.list()) {
        if (old is File && !keep.contains(old.uri.pathSegments.last)) {
          await old.delete();
        }
      }
      client = _client();
      for (final url in urls) {
        final file = File('${dir.path}/${_name(url)}');
        try {
          if (!file.existsSync()) await _fetch(client, url, file);
          _ready[url] = file;
        } catch (e) {
          debugPrint('Gift video not saved: $e'); // the next LIVE tries again
        }
      }
    } catch (e) {
      debugPrint('Gift videos not saved: $e');
    } finally {
      client?.close();
    }
  }

  /// Written under another name first, so a cut-off download is never played.
  Future<void> _fetch(http.Client client, String url, File file) async {
    final res = await client.send(http.Request('GET', Uri.parse(url)));
    if (res.statusCode != 200) throw HttpException('${res.statusCode}');
    final part = File('${file.path}.part');
    await res.stream.timeout(const Duration(seconds: 30)).pipe(part.openWrite());
    final size = res.contentLength;
    if (size != null && await part.length() != size) {
      throw const HttpException('cut off');
    }
    await part.rename(file.path);
  }

  static String _name(String url) => Uri.parse(url).pathSegments.last;
}
