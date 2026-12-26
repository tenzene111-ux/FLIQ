import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/return_code.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// What the editor needs to know about a video file.
class MediaInfo {
  const MediaInfo({required this.seconds, required this.hasAudio});
  final double seconds;
  final bool hasAudio;
}

/// Video work on the phone (FFmpeg). Tests swap in a fake.
abstract class MediaTools {
  /// A fresh path in the app's temporary folder.
  Future<String> tempPath(String extension);

  Future<MediaInfo> probe(String path);

  /// Runs FFmpeg with [args] (which write to [out]); tries the phone's
  /// hardware encoder first, then the slower built-in one. [onSeconds] gets
  /// how far it has got. Returns false if it failed.
  Future<bool> run(
    List<String> Function(String videoCodec) args, {
    void Function(double seconds)? onSeconds,
  });

  /// Downloads [url] (an original video for a duet, or a sound) to a file.
  Future<String> download(String url, String extension);
}

class FfmpegMediaTools implements MediaTools {
  FfmpegMediaTools({http.Client? client}) : _http = client ?? http.Client();
  final http.Client _http;
  int _n = 0;

  @override
  Future<String> tempPath(String extension) async {
    final dir = await getTemporaryDirectory();
    final folder = Directory('${dir.path}/fliq-create');
    await folder.create(recursive: true);
    return '${folder.path}/${DateTime.now().microsecondsSinceEpoch}-${_n++}.$extension';
  }

  @override
  Future<MediaInfo> probe(String path) async {
    final session = await FFprobeKit.getMediaInformation(path);
    final info = session.getMediaInformation();
    final seconds = double.tryParse(info?.getDuration() ?? '') ?? 0;
    final hasAudio =
        info?.getStreams().any((s) => s.getType() == 'audio') ?? false;
    return MediaInfo(seconds: seconds, hasAudio: hasAudio);
  }

  @override
  Future<bool> run(
    List<String> Function(String videoCodec) args, {
    void Function(double seconds)? onSeconds,
  }) async {
    final hardware = Platform.isIOS ? 'h264_videotoolbox' : 'h264_mediacodec';
    for (final codec in [hardware, 'mpeg4']) {
      final session = await FFmpegKit.executeWithArgumentsAsync(
        args(codec),
        null,
        null,
        (stats) => onSeconds?.call(stats.getTime() / 1000),
      );
      // Wait for it to finish.
      while (true) {
        final code = await session.getReturnCode();
        if (code != null) {
          if (ReturnCode.isSuccess(code)) return true;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
    }
    return false;
  }

  @override
  Future<String> download(String url, String extension) async {
    final path = await tempPath(extension);
    final res = await _http.send(http.Request('GET', Uri.parse(url)));
    if (res.statusCode != 200) {
      throw HttpException('Download failed (${res.statusCode})');
    }
    final sink = File(path).openWrite();
    await res.stream.pipe(sink);
    return path;
  }
}
