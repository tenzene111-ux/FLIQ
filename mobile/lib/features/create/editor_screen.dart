import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import 'camera_screen.dart' show FilterStrip;
import 'create_tools.dart';
import 'edit_commands.dart';
import 'edit_draft.dart';
import 'filters.dart';
import 'overlay_painter.dart';
import 'post_screen.dart';
import 'sound_picker.dart';

/// The editor, like the website's: preview with filters, text and stickers
/// you can drag, trim, a sound and its volume. "Next" makes the finished
/// video on the phone and opens the post screen. Pops with the post status.
class EditorScreen extends StatefulWidget {
  const EditorScreen({super.key, required this.draft});

  final EditDraft draft;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  EditDraft get d => widget.draft;
  VideoPlayerController? _video;
  VideoPlayerController? _sound;
  bool _playing = true;
  String? _busy;
  double? _busyProgress;
  int _ids = 0;

  // Drag / pinch state for a layer.
  Object? _active;
  double _scaleAtStart = 1;

  @override
  void initState() {
    super.initState();
    _openVideo();
    _openSound();
  }

  @override
  void dispose() {
    _video?.removeListener(_loop);
    _video?.dispose();
    _sound?.dispose();
    super.dispose();
  }

  Future<void> _openVideo() async {
    try {
      final v = VideoPlayerController.file(File(d.basePath));
      await v.initialize();
      if (!mounted) {
        await v.dispose();
        return;
      }
      await v.setVolume(d.originalVolume);
      v.addListener(_loop);
      setState(() => _video = v);
      await _restart();
    } catch (_) {
      // No preview (e.g. in tests); editing still works.
    }
  }

  Future<void> _openSound() async {
    final old = _sound;
    _sound = null;
    await old?.dispose();
    final s = d.sound;
    if (s == null || s.audioUrl.isEmpty) return;
    try {
      final p = VideoPlayerController.networkUrl(Uri.parse(s.audioUrl));
      await p.initialize();
      if (!mounted || d.sound?.id != s.id) {
        await p.dispose();
        return;
      }
      await p.setVolume(d.soundVolume);
      _sound = p;
      await _restart();
    } catch (_) {}
  }

  void _loop() {
    final v = _video;
    if (v == null || !_playing) return;
    final at = v.value.position.inMilliseconds / 1000;
    if (at >= d.trimEnd - 0.05 || at < d.trimStart - 0.3) _restart();
  }

  Future<void> _restart() async {
    final ms = (d.trimStart * 1000).round();
    await _video?.seekTo(Duration(milliseconds: ms));
    await _sound?.seekTo(Duration.zero);
    if (_playing) {
      await _video?.play();
      await _sound?.play();
    }
  }

  Future<void> _togglePlay() async {
    setState(() => _playing = !_playing);
    if (_playing) {
      await _video?.play();
      await _sound?.play();
    } else {
      await _video?.pause();
      await _sound?.pause();
    }
  }

  // ---- Tools ----

  Future<void> _editText([TextLayer? layer]) async {
    final result = await showFliqSheet<_TextResult>(
      context,
      title: layer == null ? 'Add text' : 'Edit text',
      builder: (_) => _TextEditor(layer: layer),
    );
    if (result == null || !mounted) return;
    setState(() {
      if (result.delete) {
        d.texts.remove(layer);
      } else if (layer != null) {
        layer
          ..text = result.text
          ..color = result.color
          ..background = result.background;
      } else if (result.text.trim().isNotEmpty) {
        d.texts.add(
          TextLayer(
            id: 't${_ids++}',
            text: result.text.trim(),
            color: result.color,
            background: result.background,
          ),
        );
      }
    });
  }

  Future<void> _addSticker() async {
    final emoji = await showFliqSheet<String>(
      context,
      title: 'Stickers',
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final e in stickerEmojis)
              InkWell(
                key: Key('sticker_$e'),
                borderRadius: BorderRadius.circular(12),
                onTap: () => Navigator.of(context).pop(e),
                child: SizedBox(
                  width: 56,
                  height: 56,
                  child: Center(
                    child: Text(e, style: const TextStyle(fontSize: 34)),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    if (emoji == null || !mounted) return;
    setState(
      () => d.stickers.add(
        StickerLayer(
          id: 's${_ids++}',
          emoji: emoji,
          y: 0.35 + 0.05 * (d.stickers.length % 4),
        ),
      ),
    );
  }

  Future<void> _filters() async {
    await showFliqSheet<void>(
      context,
      title: 'Filters',
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: FilterStrip(
            selected: d.filterId,
            onSelected: (id) {
              setState(() => d.filterId = id);
              setSheet(() {});
            },
          ),
        ),
      ),
    );
  }

  Future<void> _trim() async {
    await showFliqSheet<void>(
      context,
      title: 'Trim',
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RangeSlider(
                key: const Key('trim_slider'),
                values: RangeValues(d.trimStart, d.trimEnd),
                min: 0,
                max: d.baseSeconds,
                activeColor: FliqColors.magenta,
                onChanged: (r) {
                  if (r.end - r.start < 1) return;
                  setState(() {
                    d.trimStart = r.start;
                    d.trimEnd = r.end;
                  });
                  setSheet(() {});
                },
                onChangeEnd: (_) => _restart(),
              ),
              Text(
                '${_fmt(d.trimStart)} – ${_fmt(d.trimEnd)}  ·  ${d.seconds.toStringAsFixed(1)}s',
                style: const TextStyle(color: FliqColors.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _chooseSound() async {
    final picked = await pickSound(context, current: d.sound);
    if (picked == null || !mounted) return;
    setState(() {
      d.sound = picked;
      d.soundPath = null;
      if (d.originalVolume > 0.5) d.originalVolume = 0.5;
    });
    await _video?.setVolume(d.originalVolume);
    await _openSound();
  }

  Future<void> _volume() async {
    await showFliqSheet<void>(
      context,
      title: 'Volume',
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Original sound'),
              Slider(
                key: const Key('volume_original'),
                value: d.originalVolume,
                activeColor: FliqColors.magenta,
                onChanged: (v) {
                  setState(() => d.originalVolume = v);
                  setSheet(() {});
                  _video?.setVolume(v);
                },
              ),
              if (d.sound != null) ...[
                Text('Added sound · ${d.sound!.title}'),
                Slider(
                  key: const Key('volume_sound'),
                  value: d.soundVolume,
                  activeColor: FliqColors.magenta,
                  onChanged: (v) {
                    setState(() => d.soundVolume = v);
                    setSheet(() {});
                    _sound?.setVolume(v);
                  },
                ),
                TextButton.icon(
                  onPressed: () {
                    setState(() {
                      d.sound = null;
                      d.soundPath = null;
                    });
                    _openSound();
                    Navigator.of(context).pop();
                  },
                  icon: const Icon(Icons.music_off_outlined),
                  label: const Text('Remove sound'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ---- Export ----

  Future<void> _next() async {
    final tools = mediaToolsOf(context);
    await _video?.pause();
    await _sound?.pause();
    setState(() {
      _playing = false;
      _busy = 'Making your video';
      _busyProgress = 0;
    });
    try {
      final sound = d.sound;
      if (sound != null && d.soundPath == null && sound.audioUrl.isNotEmpty) {
        final ext = sound.audioUrl.split('?').first.split('.').last;
        d.soundPath = await tools.download(
          sound.audioUrl,
          ext.length <= 4 ? ext : 'mp3',
        );
      }
      String? overlay;
      if (d.hasOverlay) {
        final png = await renderOverlayPng(d.texts, d.stickers);
        overlay = await tools.tempPath('png');
        await File(overlay).writeAsBytes(png);
      }
      final out = await tools.tempPath('mp4');
      final ok = await tools.run(
        (codec) => exportArgs(d, out, videoCodec: codec, overlayPng: overlay),
        onSeconds: (s) {
          if (mounted) {
            setState(() => _busyProgress = (s / d.seconds).clamp(0, 1));
          }
        },
      );
      if (!ok) throw StateError('export failed');

      String? cover;
      final coverPath = await tools.tempPath('jpg');
      if (await tools.run((_) => coverArgs(out, coverPath)) &&
          await File(coverPath).exists()) {
        cover = coverPath;
      }
      if (!mounted) return;
      setState(() => _busy = null);
      final status = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => PostScreen.video(
            videoPath: out,
            seconds: d.seconds,
            coverPath: cover,
            draft: d,
          ),
        ),
      );
      if (status != null && mounted) {
        Navigator.of(context).pop(status);
      } else if (mounted) {
        setState(() => _playing = true);
        await _restart();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = null;
        _playing = true;
      });
      await _restart();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Couldn't make the video. Try again.")),
      );
    }
  }

  static String _fmt(double s) {
    final m = s ~/ 60;
    final sec = (s % 60).toStringAsFixed(1).padLeft(4, '0');
    return '$m:$sec';
  }

  @override
  Widget build(BuildContext context) {
    final filter = filterById(d.filterId);
    return PopScope(
      canPop: _busy == null,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            SafeArea(
              child: Column(
                children: [
                  Expanded(
                    child: Center(
                      child: AspectRatio(
                        aspectRatio: 9 / 16,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: LayoutBuilder(
                            builder: (context, box) =>
                                _canvas(box.biggest, filter),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                    child: Row(
                      children: [
                        if (d.sound != null)
                          Expanded(
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.music_note,
                                  size: 16,
                                  color: Colors.white70,
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    d.sound!.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          )
                        else
                          const Spacer(),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 130,
                          child: GradientButton(
                            key: const Key('editor_next'),
                            label: 'Next',
                            height: 46,
                            onPressed: _next,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            SafeArea(
              child: Align(
                alignment: Alignment.topLeft,
                child: IconButton(
                  key: const Key('editor_back'),
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(
                    Icons.arrow_back_ios_new,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            SafeArea(
              child: Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.only(right: 14, top: 6),
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        ToolButton(
                          key: const Key('tool_text'),
                          icon: Icons.text_fields,
                          label: 'Text',
                          onTap: () => _editText(),
                        ),
                        ToolButton(
                          key: const Key('tool_stickers'),
                          icon: Icons.emoji_emotions_outlined,
                          label: 'Stickers',
                          onTap: _addSticker,
                        ),
                        ToolButton(
                          key: const Key('tool_filters'),
                          icon: Icons.auto_awesome_outlined,
                          label: 'Filters',
                          active: d.filterId != 'none',
                          onTap: _filters,
                        ),
                        ToolButton(
                          key: const Key('tool_trim'),
                          icon: Icons.content_cut,
                          label: 'Trim',
                          onTap: _trim,
                        ),
                        if (d.duetOf == null)
                          ToolButton(
                            key: const Key('tool_sound'),
                            icon: Icons.music_note_outlined,
                            label: 'Sound',
                            active: d.sound != null,
                            onTap: _chooseSound,
                          ),
                        ToolButton(
                          key: const Key('tool_volume'),
                          icon: Icons.volume_up_outlined,
                          label: 'Volume',
                          onTap: _volume,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (_busy != null)
              BusyOverlay(label: _busy!, progress: _busyProgress),
          ],
        ),
      ),
    );
  }

  Widget _canvas(Size size, VideoFilter filter) {
    final v = _video;
    Widget video = v != null && v.value.isInitialized
        ? FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: v.value.size.width,
              height: v.value.size.height,
              child: VideoPlayer(v),
            ),
          )
        : const ColoredBox(color: FliqColors.surface);
    if (!filter.isNone) {
      video = ColorFiltered(
        colorFilter: ColorFilter.matrix(filter.matrix),
        child: video,
      );
    }
    return GestureDetector(
      onTap: _togglePlay,
      child: Stack(
        fit: StackFit.expand,
        children: [
          video,
          for (final s in d.stickers)
            _layer(size, s, s.x, s.y, _stickerView(s, size)),
          for (final t in d.texts)
            _layer(size, t, t.x, t.y, _textView(t, size)),
          if (!_playing)
            const Center(
              child: Icon(
                Icons.play_arrow_rounded,
                size: 72,
                color: Colors.white70,
              ),
            ),
        ],
      ),
    );
  }

  Widget _stickerView(StickerLayer s, Size size) => Text(
    s.emoji,
    style: TextStyle(fontSize: stickerSizeFor(size.height, s.scale)),
  );

  Widget _textView(TextLayer t, Size size) {
    final text = Text(
      t.text,
      textAlign: TextAlign.center,
      style: layerTextStyle(t, size.height),
    );
    if (!t.background) {
      return ConstrainedBox(
        constraints: BoxConstraints(maxWidth: size.width * 0.86),
        child: text,
      );
    }
    final pad = textSizeFor(size.height, t.scale) * 0.3;
    return Container(
      constraints: BoxConstraints(maxWidth: size.width * 0.86 + pad * 2),
      padding: EdgeInsets.all(pad),
      decoration: BoxDecoration(
        color: t.color,
        borderRadius: BorderRadius.circular(pad),
      ),
      child: text,
    );
  }

  /// A layer centred at (x, y) that can be dragged and pinched.
  Widget _layer(Size size, Object layer, double x, double y, Widget child) {
    return Positioned(
      left: 0,
      top: 0,
      child: FractionalTranslation(
        translation: const Offset(-0.5, -0.5),
        child: Transform.translate(
          offset: Offset(x * size.width, y * size.height),
          child: GestureDetector(
            key: Key(
              'layer_${layer is TextLayer ? layer.id : (layer as StickerLayer).id}',
            ),
            onTap: layer is TextLayer ? () => _editText(layer) : null,
            onLongPress: () => setState(() {
              d.texts.remove(layer);
              d.stickers.remove(layer);
            }),
            onScaleStart: (_) {
              _active = layer;
              _scaleAtStart = layer is TextLayer
                  ? layer.scale
                  : (layer as StickerLayer).scale;
            },
            onScaleUpdate: (u) {
              if (_active != layer) return;
              setState(() {
                final dx = u.focalPointDelta.dx / size.width;
                final dy = u.focalPointDelta.dy / size.height;
                final scale = (_scaleAtStart * u.scale).clamp(0.4, 4.0);
                if (layer is TextLayer) {
                  layer
                    ..x = (layer.x + dx).clamp(0.05, 0.95)
                    ..y = (layer.y + dy).clamp(0.05, 0.95)
                    ..scale = scale;
                } else if (layer is StickerLayer) {
                  layer
                    ..x = (layer.x + dx).clamp(0.05, 0.95)
                    ..y = (layer.y + dy).clamp(0.05, 0.95)
                    ..scale = scale;
                }
              });
            },
            child: child,
          ),
        ),
      ),
    );
  }
}

class _TextResult {
  const _TextResult(
    this.text,
    this.color,
    this.background, {
    this.delete = false,
  });
  final String text;
  final Color color;
  final bool background;
  final bool delete;
}

class _TextEditor extends StatefulWidget {
  const _TextEditor({this.layer});
  final TextLayer? layer;

  @override
  State<_TextEditor> createState() => _TextEditorState();
}

class _TextEditorState extends State<_TextEditor> {
  late final _controller = TextEditingController(text: widget.layer?.text);
  late Color _color = widget.layer?.color ?? textColors.first;
  late bool _background = widget.layer?.background ?? false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('text_input'),
            controller: _controller,
            autofocus: true,
            maxLength: 120,
            maxLines: 3,
            minLines: 1,
            decoration: const InputDecoration(hintText: 'Type something'),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                GestureDetector(
                  key: const Key('text_background'),
                  onTap: () => setState(() => _background = !_background),
                  child: Container(
                    width: 36,
                    height: 36,
                    margin: const EdgeInsets.only(right: 10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      color: _background ? Colors.white : Colors.transparent,
                      border: Border.all(color: Colors.white54),
                    ),
                    child: Icon(
                      Icons.format_color_fill,
                      size: 18,
                      color: _background ? Colors.black : Colors.white,
                    ),
                  ),
                ),
                for (final c in textColors)
                  GestureDetector(
                    onTap: () => setState(() => _color = c),
                    child: Container(
                      width: 30,
                      height: 30,
                      margin: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: c,
                        border: Border.all(
                          color: c == _color
                              ? FliqColors.magenta
                              : Colors.white38,
                          width: c == _color ? 3 : 1.5,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              if (widget.layer != null)
                TextButton.icon(
                  onPressed: () => Navigator.of(context)
                      .pop(_TextResult('', _color, _background, delete: true)),
                  icon: const Icon(
                    Icons.delete_outline,
                    color: FliqColors.danger,
                  ),
                  label: const Text(
                    'Delete',
                    style: TextStyle(color: FliqColors.danger),
                  ),
                ),
              const Spacer(),
              SizedBox(
                width: 120,
                child: GradientButton(
                  key: const Key('text_done'),
                  label: 'Done',
                  height: 42,
                  onPressed: () => Navigator.of(context)
                      .pop(_TextResult(_controller.text, _color, _background)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A file as a data: URL (for the cover picture).
Future<String> dataUrlOf(String path, String type) async =>
    'data:$type;base64,${base64Encode(await File(path).readAsBytes())}';
