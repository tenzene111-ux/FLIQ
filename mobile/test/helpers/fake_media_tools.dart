import 'dart:io';

import 'package:fliq_mobile/features/create/media_tools.dart';

/// Pretend video tools: every command "works" and writes a small file.
class FakeMediaTools implements MediaTools {
  FakeMediaTools({this.seconds = 6, this.fail = false});

  final double seconds;
  final bool fail;
  final runs = <List<String>>[];
  final downloads = <String>[];
  int _n = 0;
  final _dir = Directory.systemTemp.createTempSync('fliq-test');

  @override
  Future<String> tempPath(String extension) async =>
      '${_dir.path}/f${_n++}.$extension';

  @override
  Future<MediaInfo> probe(String path) async =>
      MediaInfo(seconds: seconds, hasAudio: true);

  @override
  Future<bool> run(
    List<String> Function(String videoCodec) args, {
    void Function(double seconds)? onSeconds,
  }) async {
    final a = args('h264_mediacodec');
    runs.add(a);
    if (fail) return false;
    onSeconds?.call(seconds / 2);
    File(a.last).writeAsBytesSync(List.filled(2048, 7));
    return true;
  }

  @override
  Future<String> download(String url, String extension) async {
    downloads.add(url);
    final path = await tempPath(extension);
    File(path).writeAsBytesSync(List.filled(512, 1));
    return path;
  }
}
