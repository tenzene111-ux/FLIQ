import '../cocreate/co_session.dart';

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
import 'effects.dart';
import 'face_fx.dart';
import 'face_tracker.dart';
import 'filters.dart';
import 'live_look.dart';
import 'sound_picker.dart';
import 'sound_trim.dart';

/// Picks a video from the phone's gallery.
typedef PickVideo = Future<XFile?> Function(ImageSource source);

Future<XFile?> _pickFromGallery(ImageSource source) =>
    ImagePicker().pickVideo(source: source);

enum _Panel { none, speed, filters, effects, faces, timer }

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
    this.replyTo,
    this.coSession,
  });

  final PickVideo pickVideo;
  final PickedSound? sound;
  final RemixSource? remix;
  final RemixKind? remixKind;

  /// Answering a comment with a video: shows the comment as a sticker.
  final CommentReply? replyTo;

  /// Recording the first clips of a shared FLIQ CO-CREATE project.
  final CoSession? coSession;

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
  bool _hd = true;
  double _zoom = 1;
  double _minZoom = 1;
  double _maxZoom = 1;
  double _zoomAtPinch = 1;

  _Panel _panel = _Panel.none;
  double _speed = 1;
  String _filterId = 'none';
  String _effectId = 'none';
  int _beauty = 0;
  int _timer = 0;

  // Face filters: the sticker, the face found in the latest frame, and where
  // the face went during the clip being recorded.
  String _arId = 'none';
  FacePoint? _face;
  final List<FacePoint> _track = [];
  FaceTracker? _tracker;
  bool _streaming = false;
  bool _detecting = false;
  int _lastDetectMs = 0;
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

  /// The part of the sound picked with "Adjust sound" starts here (seconds),
  /// and a copy of the sound on the phone, once fetched.
  double _soundStart = 0;
  String? _soundFile;

  /// Record your voice too while a sound plays. Off by default, as in
  /// TikTok: the phone's speaker would be picked up and the sound would be
  /// heard twice in the video.
  bool _mic = false;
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
    _tracker?.close();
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
    _streaming = false;
    _face = null;
    await old?.dispose();
    final controller = CameraController(
      description,
      // 1080p, so HD videos are filmed in HD (high is only 720p).
      ResolutionPreset.veryHigh,
      enableAudio: true,
      imageFormatGroup: faceFrameFormat,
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
    await _syncFaceStream();
  }

  // ---- Face filters ----

  bool get _arOn => _arId != 'none';

  /// Looks for the face in camera frames while a face filter is chosen and
  /// nothing is being recorded (recording streams its own frames).
  Future<void> _syncFaceStream() async {
    final camera = _camera;
    if (camera == null || !camera.value.isInitialized || _recording) return;
    try {
      if (_arOn && !_streaming) {
        await camera.startImageStream((img) => _onFrame(img, recording: false));
        _streaming = true;
      } else if (!_arOn && _streaming) {
        _streaming = false;
        await camera.stopImageStream();
      }
    } catch (_) {
      _streaming = false;
    }
    if (!_arOn && mounted) setState(() => _face = null);
  }

  Future<void> _onFrame(CameraImage image, {required bool recording}) async {
    final camera = _camera;
    if (camera == null || _detecting || !_arOn) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastDetectMs < 66) return;
    _lastDetectMs = now;
    _detecting = true;
    final t = _stopwatch.elapsedMilliseconds / 1000;
    try {
      final tracker = _tracker ??= faceTrackerOf(context);
      final face = await tracker.detect(image, camera.description, t);
      if (face == null || !mounted) return;
      if (recording && _recording) _track.add(face);
      setState(() => _face = face.found ? face : null);
    } catch (_) {
      // Skip this frame.
    } finally {
      _detecting = false;
    }
  }

  void _chooseSticker(String id) {
    setState(() => _arId = id);
    _syncFaceStream();
  }

  /// Burns the chosen face filter into a just-recorded clip. Returns the new
  /// file, or the old one if there was no face or it failed.
  Future<String> _bakeSticker(String path, List<FacePoint> track) async {
    final sticker = arStickerById(_arId);
    final width = arStickerWidth(track, sticker);
    if (sticker.isNone || width <= 0) return path;
    final tools = mediaToolsOf(context);
    setState(() {
      _busy = 'Adding ${sticker.label.toLowerCase()}';
      _busyProgress = null;
    });
    try {
      final png = await tools.tempPath('png');
      await writeStickerPng(sticker, png);
      final cmds = await tools.tempPath('txt');
      await File(cmds).writeAsString(arCommands(thinTrack(track), sticker));
      final out = await tools.tempPath('mp4');
      final ok = await tools.run(
        (codec) => arBakeArgs(
          input: path,
          stickerPng: png,
          commandsPath: cmds,
          widthFraction: width,
          out: out,
          videoCodec: codec,
        ),
      );
      return ok ? out : path;
    } catch (_) {
      return path;
    } finally {
      if (mounted) setState(() => _busy = null);
    }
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
      await p.setLooping(true);
      _soundPlayer = p;
    } catch (_) {
      // Recording still works; the sound is added in the editor.
    }
  }

  /// Where the sound is at [videoSeconds] into the video (it repeats when
  /// the video is longer than the sound).
  Duration _soundAt(double videoSeconds) {
    var at = _soundStart + videoSeconds;
    final length = _soundPlayer?.value.duration.inMilliseconds ?? 0;
    if (length > 500) at %= length / 1000;
    return Duration(milliseconds: (at * 1000).round());
  }

  /// "Adjust sound": choose which part of the sound plays (before recording).
  Future<void> _adjustSound() async {
    final s = _sound;
    if (s == null || _recording || _clips.isNotEmpty) return;
    final tools = mediaToolsOf(context);
    setState(() => _busy = 'Getting the sound');
    try {
      _soundFile ??= await tools.download(s.audioUrl, _soundExtension(s));
    } catch (_) {
      _soundFile = null;
    } finally {
      if (mounted) setState(() => _busy = null);
    }
    final file = _soundFile;
    if (file == null || !mounted) {
      _snack("Couldn't get that sound. Check your connection.");
      return;
    }
    await _soundPlayer?.pause();
    var total = s.seconds.toDouble();
    try {
      final info = await tools.probe(file);
      if (info.seconds > 0) total = info.seconds;
    } catch (_) {}
    if (!mounted) return;
    final cut = await adjustSound(
      context,
      path: file,
      soundSeconds: total,
      length: _limit,
      start: _soundStart,
    );
    if (cut != null && mounted) setState(() => _soundStart = cut.start);
  }

  Future<void> _toggleMic() async {
    setState(() => _mic = !_mic);
    if (_mic) {
      _snack(
        'Your voice is recorded too. Use headphones so the sound '
        "isn't picked up twice.",
      );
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
    _track.clear();
    try {
      if (_arOn) {
        if (_streaming) {
          _streaming = false;
          await camera.stopImageStream();
        }
        try {
          await camera.startVideoRecording(
            onAvailable: (img) => _onFrame(img, recording: true),
          );
        } catch (_) {
          await camera.startVideoRecording();
        }
      } else {
        await camera.startVideoRecording();
      }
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
      await sound.seekTo(_soundAt(_recordedSeconds));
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
      final track = List.of(_track);
      _track.clear();
      await _syncFaceStream();
      if (seconds < 0.3) return;
      final path = _arOn && track.any((f) => f.found)
          ? await _bakeSticker(file.path, track)
          : file.path;
      if (!mounted) return;
      setState(
        () => _clips.add(
          RecordedClip(
            path: path,
            seconds: seconds,
            speed: _speed,
            mirrored: _front,
            // With a sound and the mic off, the clip's own audio (the
            // sound from the speaker, picked up again) is left out.
            hasAudio: _sound == null || _mic,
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
          hd: _hd,
        ),
        onSeconds: (s) {
          if (mounted) setState(() => _busyProgress = (s / total).clamp(0, 1));
        },
      );
      if (!ok) return _fail();
      final info = await tools.probe(out);
      if (!mounted) return;
      setState(() => _busy = null);
      final draft =
          EditDraft(
              basePath: out,
              baseSeconds: info.seconds > 0 ? info.seconds : total,
              baseHasAudio: info.hasAudio,
              sound: _sound,
            )
            ..filterId = _filterId
            ..hd = _hd
            ..effectId = _effectId
            ..beauty = _beauty;
      if (_sound != null) {
        draft
          ..soundStart = _soundStart
          ..soundPath = _soundFile
          // Recorded with the mic on: keep the voice, under the sound.
          ..originalVolume = clips.any((c) => c.hasAudio) ? 0.5 : 1;
      }
      if (_duet) draft.duetOf = widget.remix;
      if (_stitch) draft.stitchOf = widget.remix;
      final reply = widget.replyTo;
      if (reply != null) {
        draft.replyTo = reply;
        // Like TikTok: the comment shows on the video, and can be moved.
        draft.texts.add(
          TextLayer(
            id: 'reply',
            text: "Reply to @${reply.username}'s comment\n${reply.text}",
            y: 0.25,
            // A white card with dark text.
            color: const Color(0xFFFFFFFF),
            background: true,
            scale: 0.8,
          ),
        );
      }
      draft
        ..clips = List.of(clips)
        ..stitchSeconds = _stitchSeconds;
      final status = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => EditorScreen(draft: draft, session: widget.coSession),
        ),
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
    setState(() {
      if (picked.id != _sound?.id) {
        _soundStart = 0;
        _soundFile = null;
      }
      _sound = picked;
    });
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
      Widget frame(Widget inside) => ClipRect(
        child: FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: size?.height ?? 720,
            height: size?.width ?? 1280,
            child: inside,
          ),
        ),
      );
      child = liveLook(
        build: () => frame(CameraPreview(camera)),
        effectId: _effectId,
        beauty: _beauty,
      );
      if (_arOn) {
        child = Stack(
          fit: StackFit.expand,
          children: [
            child,
            IgnorePointer(
              child: frame(
                CustomPaint(
                  key: const Key('ar_layer'),
                  painter: ArPainter(
                    face: _face,
                    sticker: arStickerById(_arId),
                    mirrored: _front,
                  ),
                ),
              ),
            ),
          ],
        );
      }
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
              Flexible(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: _Pill(
                        key: const Key('camera_add_sound'),
                        icon: Icons.music_note,
                        label: _sound?.label ?? 'Add sound',
                        onTap: _chooseSound,
                      ),
                    ),
                    if (_sound != null && _clips.isEmpty && !_recording)
                      IconButton(
                        key: const Key('sound_adjust'),
                        tooltip: 'Adjust sound',
                        onPressed: _adjustSound,
                        icon: const Icon(
                          Icons.content_cut,
                          color: Colors.white,
                          size: 20,
                        ),
                      ),
                  ],
                ),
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
                          key: const Key('tool_live_effects'),
                          icon: Icons.blur_on,
                          label: 'Effects',
                          active:
                              _panel == _Panel.effects ||
                              _effectId != 'none' ||
                              _beauty > 0,
                          onTap: () => setState(
                            () => _panel = _panel == _Panel.effects
                                ? _Panel.none
                                : _Panel.effects,
                          ),
                        ),
                        ToolButton(
                          key: const Key('tool_faces'),
                          icon: Icons.face_retouching_natural,
                          label: 'Faces',
                          active: _panel == _Panel.faces || _arOn,
                          onTap: () => setState(
                            () => _panel = _panel == _Panel.faces
                                ? _Panel.none
                                : _Panel.faces,
                          ),
                        ),
                        if (_sound != null && !_duet)
                          ToolButton(
                            key: const Key('tool_mic'),
                            icon: _mic ? Icons.mic : Icons.mic_off,
                            label: _mic ? 'Mic on' : 'Mic off',
                            active: _mic,
                            onTap: _toggleMic,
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
                          key: const Key('tool_hd'),
                          icon: _hd ? Icons.hd : Icons.hd_outlined,
                          label: _hd ? 'HD 1080p' : 'HD off',
                          active: _hd,
                          onTap: () => setState(() => _hd = !_hd),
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
      case _Panel.effects:
        return _LiveEffectsPanel(
          effectId: _effectId,
          beauty: _beauty,
          onEffect: (id) => setState(() => _effectId = id),
          onBeauty: (v) => setState(() => _beauty = v),
        );
      case _Panel.faces:
        return _EmojiStrip(
          keyPrefix: 'ar_',
          items: [for (final s in arStickers) (s.id, s.emoji, s.label)],
          selected: _arId,
          onSelected: _chooseSticker,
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

/// A row of round emoji choices (effects, face filters).
class _EmojiStrip extends StatelessWidget {
  const _EmojiStrip({
    required this.keyPrefix,
    required this.items,
    required this.selected,
    required this.onSelected,
  });

  final String keyPrefix;
  final List<(String, String, String)> items;
  final String selected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 84,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          for (final (id, emoji, label) in items)
            GestureDetector(
              key: Key('$keyPrefix$id'),
              onTap: () => onSelected(id),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: Column(
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.black45,
                        border: Border.all(
                          color: selected == id
                              ? FliqColors.magenta
                              : Colors.white24,
                          width: 2,
                        ),
                      ),
                      child: Text(emoji, style: const TextStyle(fontSize: 24)),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      label,
                      style: TextStyle(
                        color: selected == id ? Colors.white : Colors.white70,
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

/// Effects and beauty, shown live while filming.
class _LiveEffectsPanel extends StatelessWidget {
  const _LiveEffectsPanel({
    required this.effectId,
    required this.beauty,
    required this.onEffect,
    required this.onBeauty,
  });

  final String effectId;
  final int beauty;
  final ValueChanged<String> onEffect;
  final ValueChanged<int> onBeauty;

  @override
  Widget build(BuildContext context) {
    final later = effectId != 'none' && !liveEffectIds.contains(effectId);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              const Text(
                'Beauty',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Expanded(
                child: Slider(
                  key: const Key('live_beauty'),
                  value: beauty.toDouble(),
                  max: 3,
                  divisions: 3,
                  label: beauty == 0 ? 'Off' : '$beauty',
                  onChanged: (v) => onBeauty(v.round()),
                ),
              ),
            ],
          ),
        ),
        _EmojiStrip(
          keyPrefix: 'live_effect_',
          items: [for (final e in videoEffects) (e.id, e.emoji, e.label)],
          selected: effectId,
          onSelected: onEffect,
        ),
        if (later)
          const Padding(
            padding: EdgeInsets.only(bottom: 4),
            child: Text(
              "This effect moves with time, so you'll see it in the editor.",
              key: Key('live_effect_later'),
              style: TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ),
      ],
    );
  }
}

/// A file extension for downloading [s] (most sounds are .m4a or .mp3).
String _soundExtension(PickedSound s) {
  final ext = s.audioUrl.split('?').first.split('.').last;
  return ext.length <= 4 ? ext : 'mp3';
}
