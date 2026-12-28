import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/ui/fliq_theme.dart';

/// Sharing the phone's screen in a LIVE. Android only: an iPhone needs a
/// separate broadcast extension, which FLIQ doesn't have yet.
abstract final class ScreenShare {
  static const _channel = MethodChannel('fliq/screen_share');

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Sharp enough to read, at the screen's own shape, with the phone's sound.
  static const capture = ScreenCaptureParameters2(
    captureAudio: true,
    captureVideo: true,
    videoParams: ScreenVideoParameters(
      dimensions: VideoDimensions(width: 720, height: 1280),
      frameRate: 15,
      contentHint: VideoContentHint.contentHintDetails,
    ),
  );

  /// Keeps the host's microphone on while they use other apps.
  static Future<void> startMicService() => _call('startMic');
  static Future<void> stopMicService() => _call('stopMic');

  static Future<void> _call(String method) async {
    try {
      await _channel.invokeMethod<void>(method);
    } on PlatformException catch (e) {
      debugPrint('[screen share] $e');
    } on MissingPluginException {
      // Tests, and phones without it.
    }
  }
}

bool isScreenSource(VideoSourceType s) =>
    s == VideoSourceType.videoSourceScreen ||
    s == VideoSourceType.videoSourceScreenPrimary;

/// Whether a video should be shown whole rather than fill its space: wide
/// ones (a phone held sideways) and ones taller than any camera (a phone's
/// screen).
bool showsWhole(double? shape) => shape != null && (shape > 1 || shape < 0.52);

/// Says what viewers will see, before the phone asks for permission.
Future<bool> confirmScreenShare(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        key: const Key('share_screen_confirm'),
        icon: const Icon(Icons.screen_share_outlined, size: 40),
        title: const Text('Share your screen?'),
        content: const Text(
          'Viewers see everything on your phone, including notifications, messages and passwords you type, and hear its sound. Turn on Do Not Disturb first.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(d).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('share_screen_yes'),
            onPressed: () => Navigator.of(d).pop(true),
            child: const Text('Share screen'),
          ),
        ],
      ),
    ) ??
    false;

/// What the host sees in place of their camera while sharing. Showing the
/// screen itself here would repeat it inside itself.
class SharingCover extends StatelessWidget {
  const SharingCover({super.key, required this.onStop});
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: FliqColors.surface2,
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.screen_share_outlined,
              size: 56,
              color: FliqColors.magenta,
            ),
            const SizedBox(height: 16),
            const Text(
              "You're sharing your screen",
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            const Text(
              'Open any app. Viewers see it and still hear you.',
              textAlign: TextAlign.center,
              style: TextStyle(color: FliqColors.muted),
            ),
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('share_screen_stop'),
              onPressed: onStop,
              child: const Text('Stop sharing'),
            ),
          ],
        ),
      ),
    ),
  );
}
