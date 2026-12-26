import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:provider/provider.dart';

import '../create/create_tools.dart' show mediaToolsOf;
import '../create/edit_commands.dart' show encodeArgs;

/// Puts a finished video in the phone's gallery. Tests swap in a fake.
abstract class GallerySaver {
  /// False if the person said no to gallery access.
  Future<bool> askAccess();
  Future<void> saveVideo(String path);
}

class GalGallerySaver implements GallerySaver {
  const GalGallerySaver();

  @override
  Future<bool> askAccess() async =>
      await Gal.hasPermission(toAlbum: true) ||
      await Gal.requestPermission(toAlbum: true);

  @override
  Future<void> saveVideo(String path) => Gal.putVideo(path, album: 'FLIQ');
}

GallerySaver gallerySaverOf(BuildContext context) {
  try {
    return Provider.of<GallerySaver>(context, listen: false);
  } on ProviderNotFoundException {
    return const GalGallerySaver();
  }
}

/// FFmpeg arguments that stamp [watermark] (a PNG) on [input], switching
/// between the top left and the bottom right every 4 seconds, like TikTok.
List<String> watermarkArgs(
  String input,
  String watermark,
  String out, {
  String videoCodec = 'mpeg4',
}) => [
  '-i',
  input,
  '-i',
  watermark,
  '-filter_complex',
  "[1:v][0:v]scale2ref=w='iw*0.28':h='ow/mdar'[wm][base];"
      "[base][wm]overlay="
      "x='if(lt(mod(t\\,8)\\,4)\\,W*0.04\\,W-w-W*0.04)':"
      "y='if(lt(mod(t\\,8)\\,4)\\,H*0.06\\,H-h-H*0.12)'[v]",
  '-map',
  '[v]',
  '-map',
  '0:a?',
  ...encodeArgs(videoCodec, out),
];

/// Draws the "FLIQ @username" watermark as a PNG (transparent around it).
Future<List<int>> watermarkPng(String username) async {
  const width = 600.0, height = 220.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const shadow = [Shadow(blurRadius: 8, color: Color(0xAA000000))];
  final logo = TextPainter(
    text: const TextSpan(
      text: 'FLIQ',
      style: TextStyle(
        fontSize: 110,
        fontWeight: FontWeight.w800,
        color: Colors.white,
        letterSpacing: 4,
        shadows: shadow,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: width);
  logo.paint(canvas, Offset.zero);
  final name = TextPainter(
    text: TextSpan(
      text: '@$username',
      style: const TextStyle(
        fontSize: 54,
        fontWeight: FontWeight.w600,
        color: Colors.white,
        shadows: shadow,
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: width);
  name.paint(canvas, Offset(4, logo.height + 4));
  final image = await recorder.endRecording().toImage(
    width.toInt(),
    height.toInt(),
  );
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  return bytes!.buffer.asUint8List();
}

/// Downloads [videoUrl], adds the FLIQ watermark and saves it to the gallery.
/// Shows progress and the result as snackbars.
Future<void> saveVideoToPhone(
  BuildContext context, {
  required String videoUrl,
  required String username,
  Future<List<int>> Function(String username) makeWatermark = watermarkPng,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final tools = mediaToolsOf(context);
  final gallery = gallerySaverOf(context);
  void say(String text, {bool long = false}) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          duration: Duration(seconds: long ? 30 : 3),
        ),
      );
  }

  if (!await gallery.askAccess()) {
    say('Allow FLIQ to add to your photos to save videos.');
    return;
  }
  say('Saving video…', long: true);
  try {
    final input = await tools.download(videoUrl, 'mp4');
    final mark = await tools.tempPath('png');
    await File(mark).writeAsBytes(await makeWatermark(username));
    final out = await tools.tempPath('mp4');
    final ok = await tools.run(
      (codec) => watermarkArgs(input, mark, out, videoCodec: codec),
    );
    if (!ok) throw StateError('watermark failed');
    await gallery.saveVideo(out);
    say('Saved to your gallery.');
  } catch (e) {
    debugPrint('[save] $e');
    say("Couldn't save this video. Try again.");
  }
}
