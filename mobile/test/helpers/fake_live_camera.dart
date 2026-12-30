import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:fliq_mobile/features/live/live_camera.dart';
import 'package:flutter/material.dart';

/// Agora without a phone: remembers what it was asked to do.
class FakeEngine implements RtcEngine {
  final calls = <String, Invocation>{};
  RtcEngineEventHandler? events;

  @override
  void registerEventHandler(RtcEngineEventHandler eventHandler) =>
      events = eventHandler;

  @override
  Future<bool> isCameraZoomSupported() async => true;

  @override
  Future<double> getCameraMaxZoomFactor() async => 4;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString().split('"')[1];
    calls[name] = invocation;
    return Future<void>.value();
  }

  Object? arg(String call, [String? name]) => name == null
      ? calls[call]!.positionalArguments.first
      : calls[call]!.namedArguments[Symbol(name)];
}

class FakeLiveCamera extends LiveCamera {
  FakeLiveCamera({this.picture}) : super(FakeEngine());
  final Widget? picture;

  FakeEngine get fake => engine as FakeEngine;

  @override
  Widget view() => SizedBox.expand(
    key: const Key('my_camera'),
    child: picture ?? const ColoredBox(color: Colors.teal),
  );
}
