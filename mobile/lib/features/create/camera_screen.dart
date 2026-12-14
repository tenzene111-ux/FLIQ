import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

import '../../core/ui/fliq_theme.dart';
import 'create_tools.dart';
import 'edit_commands.dart';
import 'edit_draft.dart';
import 'editor_screen.dart';
import 'filters.dart';
import 'sound_picker.dart';

/// Picks a video from the phone's gallery.
typedef PickVideo = Future<XFile?> Function(ImageSource source);

Future<XFile?> _pickFromGallery(ImageSource source) =>
    ImagePicker().pickVideo(source: source);

enum _Panel { none, speed, filters, timer }

/// The in-app camera, like the website's: hold or tap to record pieces,
/// speed, filters, timer, flash, flip, zoom, grid, a sound to record with,
/// upload from the gallery, and duet / stitch with another video.
/// Pops with the post's status once it is posted.
class CameraScreen extends StatefulWidget {
  const CameraScreen({
    super.key,
    this.pickVideo = _pickFromGallery,
    this.sound,
    this.remix,
    this.remixKind,
  });

  final PickVideo pickVideo;
  final PickedSound? sound;
  final RemixSource? remix;
  final RemixKind? remixKind;

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver {
  List<CameraDescription> _cameras = const [];
  CameraController? _camera;
  String? _cameraError;
  bool _front = true;
  bool _flash = false;
  bool _grid = false;
  double _zoom = 1;
  double _minZoom = 1;
  double _maxZoom = 1;
  double _zoomAtPinch = 1;

  _Panel _panel = _Panel.none;
  double _speed = 1;
  String _filterId = 'none';
  int _timer = 0;
  int? _countdown;
  int _maxSeconds = 60;
  double _stitchSeconds = 5;

  final List<RecordedClip> _clips = [];
  bool _recording = false;
  final _stopwatch = Stopwatch();
  Timer? _ticker;
  bool _holding = false;

  PickedSound? _sound;
  VideoPlayerController? _soundPlayer;
  VideoPlayerController? _remixPlayer;

  String? _busy;
  double? _busyProgress;

  bool get _duet => widget.remixKind == RemixKind.duet && widget.remix != null;
  bool get _stitch =>
      widget.remixKind == RemixKind.stitch && widget.remix != null;

  double get _recordedSeconds =>
      _clips.fold<double>(0, (t, c) => t + c.finalSeconds) +
      (_recording ? _stopwatch.elapsedMilliseconds / 1000 / _speed : 0);

  double get _limit => _duet
      ? widget.remix!.seconds.clamp(1, 600).toDouble()
      : _maxSeconds.toDouble() - (_stitch ? _stitchSeconds : 0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sound = widget.sound;
    if (_duet) _maxSeconds = widget.remix!.seconds.ceil();
    _openCamera();
    if (_sound != null) _loadSound();
    if (widget.remix != null) _loadRemix();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _camera?.dispose();
    _soundPlayer?.dispose();
    _remixPlayer?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final camera = _camera;
    if (camera == null || !camera.value.isInitialized) return;
    if (state == AppLifecycleState.inactive) {
      if (_recording) _stop();
      camera.dispose();
      _camera = null;
    } else if (state == AppLifecycleState.resumed) {
      _startController();
    }
  }

  Future<void> _openCamera() async {
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) throw StateError('no camera');
      await _startController();
    } catch (_) {
      if (mounted) {
        setState(
          () => _cameraError = "Can't open the camera. Check FLIQ is allowed to use it, or upload a video.",
        );
      }
    }
  }

  Future<void> _startController() async {
    final want = _front ? CameraLensDirection.front : CameraLensDirection.back;
    final description = _cameras.firstWhere(
      (c) => c.lensDirection == want,
      orElse: () => _cameras.first,
    );
    final old = _camera;
    _camera = null;
    await old?.dispose();
    final controller = CameraController(
      description,
      ResolutionPreset.high,
      enableAudio: true,
    );
    try {
      await controller.initialize();
      _minZoom = await controller.getMinZoomLevel();
      _maxZoom = (await controller.getMaxZoomLevel()).clamp(1, 8);
      _zoom = _minZoom;
      if (_flash && !_front) await controller.setFlashMode(FlashMode.torch);
    } catch (_) {
      await controller.dispose();
      if (mounted) {
        setState(
          () => _cameraError = "Can't open the camera. Check FLIQ is allowed to use it, or upload a video.",
        );
      }
      return;
    }
    if (!mounted) {
      await controller.dispose();
      return;
    }
    setState(() {
      _camera = controller;
      _cameraError = null;
    });
  }

  Future<void> _loadSound() async {
    final s = _sound;
    if (s == null || s.audioUrl.isEmpty) return;
    final old = _soundPlayer;
    _soundPlayer = null;
    await old?.dispose();
    try {
      final p = VideoPlayerController.networkUrl(Uri.parse(s.audioUrl));
      await p.initialize();
      if (!mounted || _sound?.id != s.id) {
        await p.dispose();
        return;
      }
      _soundPlayer = p;
    } catch (_) {
      // Recording still works; the sound is added in the editor.
    }
  }

  Future<void> _loadRemix() async {
    try {
      final p = VideoPlayerController.file(File(widget.remix!.path));
      await p.initialize();
      if (!mounted) {
        await p.dispose();
        return;
      }
      setState(() => _remixPlayer = p);
    } catch (_) {}
  }

  // ---- Recording ----

  Future<void> _toggleRecord() async {
    if (_recording) {
      await _stop();
    } else if (_timer > 0) {
      await _runCountdown();
    } else {
      await _start();
    }
  }

  Future<void> _runCountdown() async {
    for (var i = _timer; i > 0; i--) {
      if (!mounted) return;
      setState(() => _countdown = i);
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    if (!mounted) return;
    setState(() => _countdown = null);
    await _start();
  }

  Future<void> _start() async {
    final camera = _camera;
    if (camera == null || _recording || _recordedSeconds >= _limit) return;
    try {
      await camera.startVideoRecording();
    } catch (_) {
      _snack("Couldn't start recording.");
      return;
    }
    _stopwatch
      ..reset()
      ..start();
    setState(() {
      _recording = true;
      _panel = _Panel.none;
    });
    final at = Duration(milliseconds: (_recordedSeconds * 1000).round());
    final sound = _soundPlayer;
    if (sound != null) {
      await sound.setPlaybackSpeed(1 / _speed);
      await sound.seekTo(at);
      await sound.play();
    }
    final remix = _remixPlayer;
    if (_duet && remix != null) {
      await remix.seekTo(at);
      await remix.play();
    }
    _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted) return;
      if (_recordedSeconds >= _limit) {
        _stop();
      } else {
        setState(() {});
      }
    });
  }

  Future<void> _stop() async {
    final camera = _camera;
    if (!_recording || camera == null) return;
    _ticker?.cancel();
    _stopwatch.stop();
    setState(() => _recording = false);
    await _soundPlayer?.pause();
    await _remixPlayer?.pause();
    try {
      final file = await camera.stopVideoRecording();
      final seconds = _stopwatch.elapsedMilliseconds / 1000;
      if (seconds < 0.3) return;
      setState(
        () => _clips.add(
          RecordedClip(
            path: file.path,
            seconds: seconds,
            speed: _speed,
            mirrored: _front,
          ),
        ),
      );
    } catch (_) {
      _snack("Couldn't save that clip.");
    }
  }

  void _deleteLast() {
    if (_clips.isEmpty || _recording) return;
    setState(() => _clips.removeLast());
  }

  // ---- Finishing ----

  Future<void> _upload() async {
    if (_recording) return;
    final XFile? file;
    try {
      file = await widget.pickVideo(ImageSource.gallery);
    } catch (_) {
      _snack("Couldn't open your videos. Check FLIQ can use your photos.");
      return;
    }
    if (file == null || !mounted) return;
    final tools = mediaToolsOf(context);
    setState(() => _busy = 'Getting your video ready');
    try {
      final info = await tools.probe(file.path);
      await _finish([
        RecordedClip(
          path: file.path,
          seconds: info.seconds <= 0 ? 15 : info.seconds,
          hasAudio: info.hasAudio,
        ),
      ]);
    } catch (_) {
      _fail();
    }
  }

  Future<void> _done() async {
    if (_recording) await _stop();
    if (_clips.isEmpty) return;
    await _finish(List.of(_clips));
  }

  /// Joins the clips into one video and opens the editor.
  Future<void> _finish(List<RecordedClip> clips) async {
    final tools = mediaToolsOf(context);
    final total =
        clips.fold<double>(0, (t, c) => t + c.finalSeconds) +
        (_stitch ? _stitchSeconds : 0);
    setState(() {
      _busy = 'Getting your video ready';
      _busyProgress = 0;
    });
    try {
      final out = await tools.tempPath('mp4');
      final ok = await tools.run(
        (codec) => joinArgs(
          clips,
          out,
          videoCodec: codec,
          duet: _duet ? widget.remix : null,
          stitch: _stitch ? widget.remix : null,
          stitchSeconds: _stitchSeconds,
        ),
        onSeconds: (s) {
          if (mounted) setState(() => _busyProgress = (s / total).clamp(0, 1));
        },
      );
      if (!ok) return _fail();
      final info = await tools.probe(out);
      if (!mounted) return;
      setState(() => _busy = null);
      final draft = EditDraft(
        basePath: out,
        baseSeconds: info.seconds > 0 ? info.seconds : total,
        baseHasAudio: info.hasAudio,
        sound: _sound,
      )..filterId = _filterId;
      if (_sound != null) draft.originalVolume = 0.5;
      if (_duet) draft.duetOf = widget.remix;
      if (_stitch) draft.stitchOf = widget.remix;
      draft
        ..clips = List.of(clips)
        ..stitchSeconds = _stitchSeconds;
      final status = await Navigator.of(context).push<String>(
        MaterialPageRoute(builder: (_) => EditorScreen(draft: draft)),
      );
      if (status != null && mounted) Navigator.of(context).pop(status);
    } catch (_) {
      _fail();
    }
  }

  void _fail() {
    if (!mounted) return;
    setState(() {
      _busy = null;
      _busyProgress = null;
    });
    _snack("Couldn't prepare that video. Try again or pick another one.");
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  // ---- Controls ----

  Future<void> _flip() async {
    if (_recording) return;
    setState(() => _front = !_front);
    if (_cameras.isNotEmpty) await _startController();
  }

  Future<void> _toggleFlash() async {
    setState(() => _flash = !_flash);
    try {
      await _camera?.setFlashMode(
        _flash && !_front ? FlashMode.torch : FlashMode.off,
      );
    } catch (_) {}
  }

  Future<void> _setZoom(double z) async {
    final v = z.clamp(_minZoom, _maxZoom).toDouble();
    setState(() => _zoom = v);
    try {
      await _camera?.setZoomLevel(v);
    } catch (_) {}
  }

  Future<void> _chooseSound() async {
    if (_recording || _duet) return;
    final picked = await pickSound(context, current: _sound);
    if (picked == null || !mounted) return;
    setState(() => _sound = picked);
    await _loadSound();
  }

  @override
  Widget build(BuildContext context) {
    final filter = filterById(_filterId);
    final preview = _cameraPreview(filter);
    return PopScope(
      canPop: _busy == null && !_recording,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                onScaleStart: (_) => _zoomAtPinch = _zoom,
                onScaleUpdate: (d) => _setZoom(_zoomAtPinch * d.scale),
                onDoubleTap: _flip,
                child: _duet
                    ? Row(
                        children: [
                          Expanded(child: _remixView()),
                          Expanded(child: preview),
                        ],
                      )
                    : preview,
              ),
            ),
            if (_grid) const Positioned.fill(child: _Grid()),
            SafeArea(child: _overlay()),
            if (_countdown != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: Center(
                    child: Text(
                      '$_countdown',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 120,
                        fontWeight: FontWeight.w800,
                        shadows: [Shadow(blurRadius: 20, color: Colors.black)],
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

  Widget _cameraPreview(VideoFilter filter) {
    final camera = _camera;
    Widget child;
    if (camera != null && camera.value.isInitialized) {
      final size = camera.value.previewSize;
      child = ClipRect(
        child: FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: size?.height ?? 720,
            height: size?.width ?? 1280,
            child: CameraPreview(camera),
          ),
        ),
      );
    } else {
      child = Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            _cameraError ?? '',
            key: const Key('camera_error'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: FliqColors.muted),
          ),
        ),
      );
    }
    if (filter.isNone) return child;
    return ColorFiltered(
      colorFilter: ColorFilter.matrix(filter.matrix),
      child: child,
    );
  }

  Widget _remixView() {
    final p = _remixPlayer;
    if (p == null || !p.value.isInitialized) {
      return const ColoredBox(color: FliqColors.surface);
    }
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: p.value.size.width,
          height: p.value.size.height,
          child: VideoPlayer(p),
        ),
      ),
    );
  }

  Widget _overlay() {
    final hasClips = _clips.isNotEmpty;
    return Column(
      children: [
        // Progress of the recording, in pieces.
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: _ProgressBar(
            clips: _clips,
            recordingSeconds: _recording
                ? _stopwatch.elapsedMilliseconds / 1000 / _speed
                : 0,
            limit: _limit,
          ),
        ),
        Row(
          children: [
            IconButton(
              key: const Key('camera_close'),
              onPressed: _recording
                  ? null
                  : () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.close, color: Colors.white, size: 28),
            ),
            const Spacer(),
            if (!_duet && !_stitch)
              _Pill(
                key: const Key('camera_add_sound'),
                icon: Icons.music_note,
                label: _sound?.label ?? 'Add sound',
                onTap: _chooseSound,
              )
            else
              _Pill(
                icon: _duet ? Icons.view_column_outlined : Icons.content_cut,
                label:
                    '${_duet ? 'Duet' : 'Stitch'} with @${widget.remix!.username}',
                onTap: () {},
              ),
            const Spacer(),
            const SizedBox(width: 48),
          ],
        ),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Spacer(),
              if (!_recording)
                Padding(
                  padding: const EdgeInsets.only(right: 8, top: 4),
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        ToolButton(
                          key: const Key('tool_flip'),
                          icon: Icons.flip_camera_ios_outlined,
                          label: 'Flip',
                          onTap: _flip,
                        ),
                        ToolButton(
                          key: const Key('tool_speed'),
                          icon: Icons.speed,
                          label: 'Speed',
                          active: _panel == _Panel.speed,
                          onTap: () => setState(
                            () => _panel = _panel == _Panel.speed
                                ? _Panel.none
                                : _Panel.speed,
                          ),
                        ),
                        ToolButton(
                          key: const Key('tool_filters'),
                          icon: Icons.auto_awesome_outlined,
                          label: 'Filters',
                          active: _panel == _Panel.filters,
                          onTap: () => setState(
                            () => _panel = _panel == _Panel.filters
                                ? _Panel.none
                                : _Panel.filters,
                          ),
                        ),
                        ToolButton(
                          key: const Key('tool_timer'),
                          icon: Icons.timer_outlined,
                          label: _timer == 0 ? 'Timer' : '${_timer}s',
                          active: _timer > 0,
                          onTap: () => setState(
                            () => _panel = _panel == _Panel.timer
                                ? _Panel.none
                                : _Panel.timer,
                          ),
                        ),
                        ToolButton(
                          icon: _flash ? Icons.flash_on : Icons.flash_off,
                          label: 'Flash',
                          active: _flash,
                          onTap: _toggleFlash,
                        ),
                        ToolButton(
                          icon: Icons.grid_3x3,
                          label: 'Grid',
                          active: _grid,
                          onTap: () => setState(() => _grid = !_grid),
                        ),
                        if (_maxZoom > _minZoom)
                          ToolButton(
                            icon: Icons.zoom_in,
                            label: '${_zoom.toStringAsFixed(1)}x',
                            onTap: () => _setZoom(
                              _zoom >= _maxZoom - 0.01 ? _minZoom : _zoom + 1,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        _panelView(),
        if (!_recording && !hasClips && !_duet)
          _DurationTabs(
            value: _maxSeconds,
            onChanged: (v) => setState(() => _maxSeconds = v),
          ),
        if (_stitch && !hasClips && !_recording)
          _StitchLength(
            seconds: _stitchSeconds,
            max: widget.remix!.seconds.clamp(1, 5).toDouble(),
            onChanged: (v) => setState(() => _stitchSeconds = v),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 10, 24, 18),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: hasClips
                      ? IconButton(
                          key: const Key('camera_delete_last'),
                          onPressed: _recording ? null : _deleteLast,
                          icon: const Icon(
                            Icons.backspace_outlined,
                            color: Colors.white,
                          ),
                        )
                      : _UploadButton(onTap: _upload),
                ),
              ),
              _RecordButton(
                recording: _recording,
                onTap: _toggleRecord,
                onLongPressStart: () {
                  _holding = true;
                  _start();
                },
                onLongPressEnd: () {
                  if (_holding) _stop();
                  _holding = false;
                },
              ),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: hasClips && !_recording
                      ? GestureDetector(
                          key: const Key('camera_done'),
                          onTap: _done,
                          child: Container(
                            width: 44,
                            height: 44,
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: FliqColors.brandDiagonal,
                            ),
                            child: const Icon(Icons.check, color: Colors.white),
                          ),
                        )
                      : const SizedBox(),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _panelView() {
    switch (_panel) {
      case _Panel.none:
        return const SizedBox();
      case _Panel.speed:
        return _ChoiceRow<double>(
          values: recordSpeeds,
          selected: _speed,
          label: speedLabel,
          onSelected: (v) => setState(() => _speed = v),
        );
      case _Panel.timer:
        return _ChoiceRow<int>(
          values: const [0, 3, 10],
          selected: _timer,
          label: (v) => v == 0 ? 'Off' : '${v}s',
          onSelected: (v) => setState(() {
            _timer = v;
            _panel = _Panel.none;
          }),
        );
      case _Panel.filters:
        return FilterStrip(
          selected: _filterId,
          onSelected: (id) => setState(() => _filterId = id),
        );
    }
  }
}

/// A row of filter swatches; shared with the editor.
class FilterStrip extends StatelessWidget {
  const FilterStrip({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final String selected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 92,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          for (final f in videoFilters)
            GestureDetector(
              key: Key('filter_${f.id}'),
              onTap: () => onSelected(f.id),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: Column(
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: selected == f.id
                              ? FliqColors.magenta
                              : Colors.white24,
                          width: 2,
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(11),
                        child: ColorFiltered(
                          colorFilter: ColorFilter.matrix(f.matrix),
                          child: const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  Color(0xFFF59E0B),
                                  Color(0xFFEC4899),
                                  Color(0xFF3B82F6),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      f.label,
                      style: TextStyle(
                        color: selected == f.id ? Colors.white : Colors.white70,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ChoiceRow<T> extends StatelessWidget {
  const _ChoiceRow({
    required this.values,
    required this.selected,
    required this.label,
    required this.onSelected,
  });

  final List<T> values;
  final T selected;
  final String Function(T) label;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 32, vertical: 6),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          for (final v in values)
            Expanded(
              child: GestureDetector(
                key: Key('choice_${label(v)}'),
                onTap: () => onSelected(v),
                child: Container(
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: v == selected ? Colors.white : Colors.transparent,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Text(
                    label(v),
                    style: TextStyle(
                      color: v == selected ? Colors.black : Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DurationTabs extends StatelessWidget {
  const _DurationTabs({required this.value, required this.onChanged});
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    String label(int s) => s >= 60 ? '${s ~/ 60}m' : '${s}s';
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (final s in maxDurations)
            GestureDetector(
              key: Key('duration_$s'),
              onTap: () => onChanged(s),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Text(
                  label(s),
                  style: TextStyle(
                    color: s == value ? Colors.white : Colors.white60,
                    fontWeight: s == value ? FontWeight.w800 : FontWeight.w600,
                    shadows: const [Shadow(blurRadius: 4, color: Colors.black)],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _StitchLength extends StatelessWidget {
  const _StitchLength({
    required this.seconds,
    required this.max,
    required this.onChanged,
  });

  final double seconds;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(
        children: [
          Text(
            'Use first ${seconds.toStringAsFixed(1)}s',
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
          Expanded(
            child: Slider(
              value: seconds.clamp(1, max),
              min: max <= 1 ? 0.5 : 1,
              max: max,
              onChanged: onChanged,
              activeColor: FliqColors.magenta,
            ),
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 220),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.black45,
          borderRadius: BorderRadius.circular(99),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: 16),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UploadButton extends StatelessWidget {
  const _UploadButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const Key('camera_upload'),
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white, width: 2),
            ),
            child: const Icon(
              Icons.photo_library_outlined,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Upload',
            style: TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _RecordButton extends StatelessWidget {
  const _RecordButton({
    required this.recording,
    required this.onTap,
    required this.onLongPressStart,
    required this.onLongPressEnd,
  });

  final bool recording;
  final VoidCallback onTap;
  final VoidCallback onLongPressStart;
  final VoidCallback onLongPressEnd;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: recording ? 'Stop recording' : 'Record',
      child: GestureDetector(
        key: const Key('record_button'),
        onTap: onTap,
        onLongPressStart: (_) => onLongPressStart(),
        onLongPressEnd: (_) => onLongPressEnd(),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: recording ? 88 : 78,
          height: recording ? 88 : 78,
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withValues(alpha: recording ? 0.5 : 0.9),
              width: 5,
            ),
          ),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            margin: EdgeInsets.all(recording ? 18 : 0),
            decoration: BoxDecoration(
              color: FliqColors.danger,
              borderRadius: BorderRadius.circular(recording ? 8 : 40),
            ),
          ),
        ),
      ),
    );
  }
}

class _ProgressBar extends StatelessWidget {
  const _ProgressBar({
    required this.clips,
    required this.recordingSeconds,
    required this.limit,
  });

  final List<RecordedClip> clips;
  final double recordingSeconds;
  final double limit;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        double x(double s) => (s / limit).clamp(0, 1) * w;
        var at = 0.0;
        final marks = <double>[];
        for (final c in clips) {
          at += c.finalSeconds;
          marks.add(at);
        }
        return SizedBox(
          height: 5,
          child: Stack(
            children: [
              Container(
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              Container(
                width: x(at + recordingSeconds),
                decoration: BoxDecoration(
                  gradient: FliqColors.brandGradient,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              for (final m in marks)
                Positioned(
                  left: (x(m) - 1).clamp(0, w),
                  top: 0,
                  bottom: 0,
                  child: Container(width: 2, color: Colors.white),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _Grid extends StatelessWidget {
  const _Grid();

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(child: CustomPaint(painter: _GridPainter()));
  }
}

class _GridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Colors.white38
      ..strokeWidth = 1;
    for (final f in [1 / 3, 2 / 3]) {
      canvas.drawLine(
        Offset(size.width * f, 0),
        Offset(size.width * f, size.height),
        p,
      );
      canvas.drawLine(
        Offset(0, size.height * f),
        Offset(size.width, size.height * f),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
