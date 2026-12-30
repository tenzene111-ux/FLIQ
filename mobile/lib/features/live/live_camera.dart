import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How the host likes to look, kept on this phone for the next LIVE.
class LiveLook {
  const LiveLook({
    this.smooth = 0,
    this.brighten = 0,
    this.sharpen = 0,
    this.lowLight = false,
    this.mirror = false,
  });

  final double smooth;
  final double brighten;
  final double sharpen;

  /// Clears up a dark room.
  final bool lowLight;

  /// Viewers see the front camera flipped, the way the host sees themselves.
  final bool mirror;

  bool get beauty => smooth > 0 || brighten > 0 || sharpen > 0;

  LiveLook copyWith({
    double? smooth,
    double? brighten,
    double? sharpen,
    bool? lowLight,
    bool? mirror,
  }) => LiveLook(
    smooth: smooth ?? this.smooth,
    brighten: brighten ?? this.brighten,
    sharpen: sharpen ?? this.sharpen,
    lowLight: lowLight ?? this.lowLight,
    mirror: mirror ?? this.mirror,
  );

  static Future<LiveLook> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      return LiveLook(
        smooth: p.getDouble('live_smooth') ?? 0,
        brighten: p.getDouble('live_brighten') ?? 0,
        sharpen: p.getDouble('live_sharpen') ?? 0,
        lowLight: p.getBool('live_low_light') ?? false,
        mirror: p.getBool('live_mirror') ?? false,
      );
    } catch (_) {
      return const LiveLook();
    }
  }

  Future<void> save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setDouble('live_smooth', smooth);
      await p.setDouble('live_brighten', brighten);
      await p.setDouble('live_sharpen', sharpen);
      await p.setBool('live_low_light', lowLight);
      await p.setBool('live_mirror', mirror);
    } catch (_) {
      // Only this LIVE keeps the look then.
    }
  }
}

/// What a camera sends. Without this Agora sends 960x540 at 15 pictures a
/// second, which looks soft and jumpy on a whole phone screen. Portrait
/// always, so holding the phone sideways can't turn the picture over. Guests
/// have a small place on the screen, so they send a small picture.
VideoEncoderConfiguration liveQuality({
  required bool guest,
  bool mirror = false,
}) => VideoEncoderConfiguration(
  dimensions: guest
      ? const VideoDimensions(width: 360, height: 640)
      : const VideoDimensions(width: 720, height: 1280),
  frameRate: guest ? 15 : 30,
  bitrate: 0, // Agora's own choice for the size
  orientationMode: OrientationMode.orientationModeFixedPortrait,
  mirrorMode: mirror
      ? VideoMirrorModeType.videoMirrorModeEnabled
      : VideoMirrorModeType.videoMirrorModeDisabled,
);

/// The phone's camera and the Agora connection that sends it. Opened on the
/// setup screen so the host sees themselves first, then handed to the room.
class LiveCamera extends ChangeNotifier {
  LiveCamera(this.engine);

  final RtcEngine engine;

  LiveLook look = const LiveLook();
  bool front = true;
  bool torch = false;
  double zoom = 1;
  double maxZoom = 1;

  /// Viewers don't get the picture right now.
  bool off = false;

  /// The camera is running on this phone.
  bool previewing = false;

  bool _guest = false;
  bool _closed = false;

  /// The phone has one engine at a time: a new one waits for the last to stop.
  static Future<void> _closing = Future.value();

  static LiveCamera? _current;

  /// One opening at a time, so a late one can't take the engine from the next.
  static Future<void> _opening = Future.value();

  static Future<LiveCamera> open(String appId) {
    final camera = _opening.then((_) => _open(appId));
    _opening = camera.then((_) {}, onError: (_) {});
    return camera;
  }

  static Future<LiveCamera> _open(String appId) async {
    await _current?.close();
    await _closing;
    final engine = createAgoraRtcEngine();
    await engine.initialize(
      RtcEngineContext(
        appId: appId,
        channelProfile: ChannelProfileType.channelProfileLiveBroadcasting,
      ),
    );
    return _current = LiveCamera(engine);
  }

  Future<void> close() {
    if (_closed) return _closing;
    _closed = true;
    if (_current == this) _current = null;
    return _closing = () async {
      try {
        await engine.leaveChannel();
      } catch (_) {}
      try {
        await engine.release();
      } catch (_) {}
    }();
  }

  /// Turns the camera on with the right quality and the host's look.
  Future<void> start({bool guest = false}) async {
    _guest = guest;
    await engine.enableVideo();
    if (!previewing) {
      look = await LiveLook.load();
      // Extras: a phone that can't do one of them still goes LIVE.
      await _try(
        () => engine.setVideoScenario(
          VideoApplicationScenarioType.applicationScenarioLiveshow,
        ),
      );
    }
    await _sendQuality();
    await engine.startPreview();
    previewing = true;
    await _applyLook();
    await _readZoom();
    notifyListeners();
  }

  Future<void> stop() async {
    await engine.stopPreview();
    previewing = false;
    torch = false;
    notifyListeners();
  }

  /// After sharing the screen the camera comes back as it was.
  Future<void> resume() async {
    await engine.startPreview();
    previewing = true;
    notifyListeners();
  }

  Future<void> _try(Future<void> Function() change) async {
    try {
      await change();
    } catch (e) {
      debugPrint('LIVE camera: $e');
    }
  }

  Future<void> _sendQuality() => _try(
    () => engine.setVideoEncoderConfiguration(
      liveQuality(guest: _guest, mirror: look.mirror && front),
    ),
  );

  Future<void> _applyLook() async {
    await _try(
      () => engine.setBeautyEffectOptions(
        enabled: look.beauty,
        options: BeautyOptions(
          lighteningContrastLevel:
              LighteningContrastLevel.lighteningContrastNormal,
          lighteningLevel: look.brighten,
          smoothnessLevel: look.smooth,
          rednessLevel: look.brighten * 0.2,
          sharpnessLevel: look.sharpen,
        ),
      ),
    );
    await _try(
      () => engine.setLowlightEnhanceOptions(
        enabled: look.lowLight,
        options: const LowlightEnhanceOptions(
          mode: LowLightEnhanceMode.lowLightEnhanceAuto,
          level: LowLightEnhanceLevel.lowLightEnhanceLevelFast,
        ),
      ),
    );
  }

  Future<void> _readZoom() async {
    zoom = 1;
    maxZoom = 1;
    await _try(() async {
      if (await engine.isCameraZoomSupported()) {
        maxZoom = (await engine.getCameraMaxZoomFactor()).clamp(1.0, 8.0);
      }
    });
  }

  Future<void> setLook(LiveLook next, {bool save = true}) async {
    final mirrored = next.mirror != look.mirror;
    look = next;
    notifyListeners();
    if (mirrored) {
      await _sendQuality();
    } else {
      await _applyLook();
    }
    if (save) await look.save();
  }

  Future<void> flip() async {
    if (torch) await setTorch(false);
    await engine.switchCamera();
    front = !front;
    if (look.mirror) await _sendQuality();
    await _readZoom();
    notifyListeners();
  }

  /// The light next to the back camera. False when the phone can't.
  Future<bool> setTorch(bool on) async {
    try {
      await engine.setCameraTorchOn(on);
      torch = on;
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> setZoom(double value) async {
    final next = value.clamp(1.0, maxZoom);
    if (next == zoom) return;
    zoom = next;
    notifyListeners();
    await _try(() => engine.setCameraZoomFactor(next));
  }

  /// Stops or restarts the picture viewers get.
  Future<void> setOff(bool value) async {
    await engine.muteLocalVideoStream(value);
    off = value;
    notifyListeners();
  }

  /// The host's own picture, filling its space.
  Widget view() => AgoraVideoView(
    controller: VideoViewController(
      rtcEngine: engine,
      canvas: const VideoCanvas(uid: 0),
    ),
  );
}

/// Pinch to zoom and double tap to flip, over the host's own picture.
class CameraGestures extends StatefulWidget {
  const CameraGestures({super.key, required this.camera, required this.child});
  final LiveCamera camera;
  final Widget child;

  @override
  State<CameraGestures> createState() => _CameraGesturesState();
}

class _CameraGesturesState extends State<CameraGestures> {
  double _from = 1;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onDoubleTap: () => widget.camera.flip().ignore(),
    onScaleStart: (_) => _from = widget.camera.zoom,
    onScaleUpdate: (d) {
      if (d.pointerCount > 1) widget.camera.setZoom(_from * d.scale);
    },
    child: widget.child,
  );
}

/// Keeps LIVE screens upright, so the picture never turns with the phone.
abstract final class Upright {
  static int _screens = 0;

  static void hold() {
    if (_screens++ == 0) {
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    }
  }

  static void letGo() {
    if (--_screens == 0) SystemChrome.setPreferredOrientations([]);
  }
}
