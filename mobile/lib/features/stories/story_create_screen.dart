import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../core/data/fliq_api.dart';
import '../../core/networking/api_client.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';

/// Preview a picture or video, add a line of text, and share it as a story.
/// Pops with true once posted.
class StoryCreateScreen extends StatefulWidget {
  const StoryCreateScreen({super.key, required this.file});

  final XFile file;

  @override
  State<StoryCreateScreen> createState() => _StoryCreateScreenState();
}

class _StoryCreateScreenState extends State<StoryCreateScreen> {
  final _text = TextEditingController();
  VideoPlayerController? _video;
  bool _busy = false;
  double _progress = 0;

  bool get _isVideo {
    final type = widget.file.mimeType ?? '';
    if (type.startsWith('video/')) return true;
    final n = widget.file.name.toLowerCase();
    return n.endsWith('.mp4') ||
        n.endsWith('.mov') ||
        n.endsWith('.m4v') ||
        n.endsWith('.webm');
  }

  String get _contentType {
    final t = widget.file.mimeType;
    if (t != null && t.isNotEmpty) return t;
    final n = widget.file.name.toLowerCase();
    if (n.endsWith('.mov')) return 'video/quicktime';
    if (n.endsWith('.webm')) return 'video/webm';
    if (n.endsWith('.m4v')) return 'video/x-m4v';
    if (n.endsWith('.mp4')) return 'video/mp4';
    if (n.endsWith('.png')) return 'image/png';
    if (n.endsWith('.webp')) return 'image/webp';
    if (n.endsWith('.gif')) return 'image/gif';
    return 'image/jpeg';
  }

  @override
  void initState() {
    super.initState();
    if (_isVideo) _openVideo();
  }

  Future<void> _openVideo() async {
    try {
      final v = VideoPlayerController.file(File(widget.file.path));
      await v.initialize();
      await v.setLooping(true);
      await v.play();
      if (!mounted) {
        await v.dispose();
        return;
      }
      setState(() => _video = v);
    } catch (_) {}
  }

  @override
  void dispose() {
    _video?.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _share() async {
    setState(() {
      _busy = true;
      _progress = 0;
    });
    await _video?.pause();
    if (!mounted) return;
    final api = context.read<FliqApi>();
    try {
      await api.postStory(
        UploadFile(
          name: widget.file.name,
          contentType: _contentType,
          length: await widget.file.length(),
          open: widget.file.openRead,
        ),
        text: _text.text,
        onProgress: (f) {
          if (mounted) setState(() => _progress = f);
        },
      );
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = _video;
    Widget media;
    if (_isVideo) {
      media = v != null && v.value.isInitialized
          ? FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: v.value.size.width,
                height: v.value.size.height,
                child: VideoPlayer(v),
              ),
            )
          : const ColoredBox(color: FliqColors.surface);
    } else {
      media = Image.file(
        File(widget.file.path),
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const ColoredBox(color: FliqColors.surface),
      );
    }
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            media,
            if (_text.text.trim().isNotEmpty)
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(
                    _text.text,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      shadows: [Shadow(blurRadius: 8, color: Colors.black)],
                    ),
                  ),
                ),
              ),
            SafeArea(
              child: Column(
                children: [
                  Align(
                    alignment: Alignment.topLeft,
                    child: IconButton(
                      onPressed: _busy
                          ? null
                          : () => Navigator.of(context).maybePop(),
                      icon: const Icon(
                        Icons.close,
                        color: Colors.white,
                        size: 28,
                      ),
                    ),
                  ),
                  const Spacer(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: Column(
                      children: [
                        TextField(
                          key: const Key('story_text'),
                          controller: _text,
                          maxLength: 200,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            hintText: 'Add text (optional)',
                            counterText: '',
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (_busy)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(99),
                            child: LinearProgressIndicator(
                              value: _progress > 0 ? _progress : null,
                              minHeight: 6,
                              color: FliqColors.magenta,
                              backgroundColor: Colors.white12,
                            ),
                          )
                        else
                          GradientButton(
                            key: const Key('share_story'),
                            label: 'Share to your story',
                            icon: Icons.arrow_upward,
                            onPressed: _share,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
