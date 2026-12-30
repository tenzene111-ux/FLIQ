import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Stands in for the phone's video player so widget tests can play videos.
class FakeVideoPlayer extends VideoPlayerPlatform {
  FakeVideoPlayer({this.size = const Size(720, 1280)});

  /// The size every video reports (wide = landscape video).
  Size size;
  final calls = <String>[];
  final volumes = <int, double>{};
  final speeds = <int, double>{};
  final looping = <int, bool>{};
  final positions = <int, Duration>{};
  final _events = <int, StreamController<VideoEvent>>{};
  int _next = 0;

  static FakeVideoPlayer install({Size size = const Size(720, 1280)}) =>
      VideoPlayerPlatform.instance = FakeVideoPlayer(size: size);

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = _next++;
    final c = StreamController<VideoEvent>();
    _events[id] = c;
    c.add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(seconds: 10),
        size: size,
      ),
    );
    return id;
  }

  @override
  Future<int?> create(DataSource dataSource) => createWithOptions(
    VideoCreationOptions(
      dataSource: dataSource,
      viewType: VideoViewType.textureView,
    ),
  );

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events[playerId]!.stream;

  @override
  Future<void> dispose(int playerId) async {
    calls.add('dispose $playerId');
    await _events.remove(playerId)?.close();
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async =>
      this.looping[playerId] = looping;

  @override
  Future<void> play(int playerId) async => calls.add('play $playerId');

  @override
  Future<void> pause(int playerId) async => calls.add('pause $playerId');

  @override
  Future<void> setVolume(int playerId, double volume) async =>
      volumes[playerId] = volume;

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async =>
      speeds[playerId] = speed;

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    calls.add('seek $playerId ${position.inMilliseconds}');
    positions[playerId] = position;
  }

  @override
  Future<Duration> getPosition(int playerId) async =>
      positions[playerId] ?? Duration.zero;

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.expand();

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  /// Plays a video to its end.
  void complete(int playerId) =>
      _events[playerId]!.add(VideoEvent(eventType: VideoEventType.completed));
}
