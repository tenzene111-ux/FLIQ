import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import 'gift_cache.dart';

/// Whether a gift's animation is a transparent video (made by
/// scripts/gift-video.mjs) rather than a Lottie file.
bool isGiftVideo(String? url) =>
    url != null &&
    Uri.tryParse(url)?.path.toLowerCase().endsWith('.mp4') == true;

/// Plays a transparent gift video once over the LIVE, with its own sound.
///
/// The file holds the gift and its transparency side by side, and
/// shaders/gift_alpha.frag puts them together. That needs Flutter's Impeller
/// renderer; on older phones without it, or if the file can't be played,
/// [onFail] is called so the built-in effect shows instead.
class GiftVideo extends StatefulWidget {
  const GiftVideo({
    super.key,
    required this.url,
    required this.onStart,
    required this.onDone,
    required this.onFail,
  });

  final String url;
  final VoidCallback onStart;
  final VoidCallback onDone;
  final VoidCallback onFail;

  /// A gift that hasn't started by then is too late to be worth showing.
  /// Gift files are up to 10 MB, which takes a while on mobile data.
  static const loadLimit = Duration(seconds: 12);

  /// Widget tests can't run Impeller; they set this to skip the shader.
  @visibleForTesting
  static bool skipShader = false;

  static Future<ui.FragmentProgram>? _program;

  @override
  State<GiftVideo> createState() => _GiftVideoState();
}

class _GiftVideoState extends State<GiftVideo> {
  late final VideoPlayerController _video;
  ui.FragmentShader? _shader;
  Timer? _limit;
  bool _started = false;
  bool _over = false;

  @override
  void initState() {
    super.initState();
    // Don't silence the LIVE underneath.
    final options = VideoPlayerOptions(mixWithOthers: true);
    final saved = GiftCache.instance.file(widget.url);
    _video = saved != null
        ? VideoPlayerController.file(saved, videoPlayerOptions: options)
        : VideoPlayerController.networkUrl(
            Uri.parse(widget.url),
            videoPlayerOptions: options,
          );
    _limit = Timer(GiftVideo.loadLimit, _fail);
    _start();
  }

  Future<void> _start() async {
    try {
      if (!GiftVideo.skipShader) {
        if (!ui.ImageFilter.isShaderFilterSupported) {
          throw UnsupportedError('No shader filters on this phone');
        }
        final program = await (GiftVideo._program ??=
            ui.FragmentProgram.fromAsset('shaders/gift_alpha.frag'));
        if (!mounted) return;
        _shader = program.fragmentShader();
      }
      await _video.initialize();
      if (!mounted || _over) return;
      _video.addListener(_watch);
      await _video.play();
      if (!mounted || _over) return;
      _limit?.cancel();
      setState(() => _started = true);
      widget.onStart();
    } catch (_) {
      // Runs after this frame: the shader check can fail during initState.
      scheduleMicrotask(_fail);
    }
  }

  void _watch() {
    final v = _video.value;
    if (v.hasError) {
      _fail();
    } else if (v.isCompleted) {
      _finish(widget.onDone);
    }
  }

  void _fail() => _finish(widget.onFail);

  void _finish(VoidCallback tell) {
    if (_over || !mounted) return;
    _over = true;
    _limit?.cancel();
    tell();
  }

  @override
  void dispose() {
    _limit?.cancel();
    _video.dispose();
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_started) return const SizedBox.expand();
    final player = VideoPlayer(_video);
    final shader = _shader;
    if (shader == null) return player;
    return GiftAlpha(shader: shader, child: player);
  }
}

/// Turns [child], a gift video frame, into the see-through gift.
///
/// The whole frame is squeezed into the visible box and the shader unpacks
/// it, because Flutter crops a filter's input to what is on screen.
class GiftAlpha extends StatelessWidget {
  const GiftAlpha({super.key, required this.shader, required this.child});

  final ui.FragmentShader shader;
  final Widget child;

  /// Gifts are portrait 9:16.
  static const giftAspect = 9 / 16;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        if (box.biggest.isEmpty) return const SizedBox.shrink();
        // Uniforms 0 and 1 are the size, which Flutter fills in.
        shader.setFloat(2, box.maxWidth / (box.maxHeight * giftAspect));
        return ImageFiltered(
          imageFilter: ui.ImageFilter.shader(
            shader,
            filterQuality: FilterQuality.low,
          ),
          child: SizedBox.fromSize(size: box.biggest, child: child),
        );
      },
    );
  }
}
