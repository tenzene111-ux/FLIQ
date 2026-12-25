import 'dart:async';
import 'dart:math' as math;

import 'package:geolocator/geolocator.dart';
import 'package:sensors_plus/sensors_plus.dart';

/// Where the phone is, for FLIQ SPOT. Only asked for while a SPOT screen is
/// open; nothing runs in the background.
class SpotFix {
  const SpotFix({
    required this.lat,
    required this.lng,
    required this.accuracyM,
    this.precise = true,
  });
  final double lat;
  final double lng;
  final double accuracyM;

  /// False when the phone only shares an approximate location (the person
  /// chose that in the phone's settings) or the position looks faked. Spots
  /// can't be left or opened then.
  final bool precise;
}

/// Why there's no location.
enum SpotLocationProblem { serviceOff, denied, deniedForever, failed }

class SpotLocationException implements Exception {
  const SpotLocationException(this.problem);
  final SpotLocationProblem problem;

  String get message => switch (problem) {
    SpotLocationProblem.serviceOff =>
      'Location is switched off on this phone. Turn it on to see spots nearby.',
    SpotLocationProblem.denied =>
      'SPOT needs your location to show what was left nearby.',
    SpotLocationProblem.deniedForever => "Location is blocked for FLIQ. Allow it in your phone's settings to use SPOT.",
    SpotLocationProblem.failed =>
      "Your location couldn't be found. Try again outside.",
  };
}

abstract class SpotLocator {
  /// The app uses the phone's GPS; tests swap in their own.
  static SpotLocator instance = GeolocatorSpotLocator();

  /// Asks for permission if needed, then finds the phone.
  Future<SpotFix> current();

  /// Opens the phone's settings for FLIQ (after location was blocked).
  Future<void> openSettings();

  /// Compass heading of the back camera in degrees (0 = north), smoothed.
  Stream<double> heading();
}

class GeolocatorSpotLocator implements SpotLocator {
  @override
  Future<SpotFix> current() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const SpotLocationException(SpotLocationProblem.serviceOff);
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.deniedForever) {
      throw const SpotLocationException(SpotLocationProblem.deniedForever);
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.unableToDetermine) {
      throw const SpotLocationException(SpotLocationProblem.denied);
    }
    try {
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 20),
        ),
      );
      var precise = !p.isMocked;
      try {
        precise =
            precise &&
            await Geolocator.getLocationAccuracy() !=
                LocationAccuracyStatus.reduced;
      } catch (_) {}
      return SpotFix(
        lat: p.latitude,
        lng: p.longitude,
        accuracyM: p.accuracy,
        precise: precise,
      );
    } on TimeoutException {
      throw const SpotLocationException(SpotLocationProblem.failed);
    } catch (_) {
      throw const SpotLocationException(SpotLocationProblem.failed);
    }
  }

  @override
  Future<void> openSettings() => Geolocator.openAppSettings();

  @override
  Stream<double> heading() {
    late StreamController<double> out;
    StreamSubscription<AccelerometerEvent>? a;
    StreamSubscription<MagnetometerEvent>? m;
    List<double>? gravity;
    List<double>? field;
    double? sx;
    double? sy;
    void emit() {
      final g = gravity;
      final f = field;
      if (g == null || f == null) return;
      final h = cameraHeading(g, f);
      if (h == null) return;
      // Smoothed as a direction, so 359° and 1° average to 0°, not 180°.
      final r = h * math.pi / 180;
      sx = sx == null ? math.sin(r) : sx! * 0.85 + math.sin(r) * 0.15;
      sy = sy == null ? math.cos(r) : sy! * 0.85 + math.cos(r) * 0.15;
      out.add((math.atan2(sx!, sy!) * 180 / math.pi + 360) % 360);
    }

    out = StreamController<double>(
      onListen: () {
        a = accelerometerEventStream(samplingPeriod: SensorInterval.uiInterval)
            .listen((e) => gravity = [e.x, e.y, e.z], onError: (_) {});
        m = magnetometerEventStream(samplingPeriod: SensorInterval.uiInterval)
            .listen((e) {
              field = [e.x, e.y, e.z];
              emit();
            }, onError: (_) {});
      },
      onCancel: () async {
        await a?.cancel();
        await m?.cancel();
      },
    );
    return out.stream;
  }
}

/// The compass direction the back camera faces, from the phone's gravity and
/// magnetic field readings (both in the phone's own axes). When the phone
/// lies flat it uses the direction the top of the phone points instead.
/// Returns null when the readings can't give a direction.
double? cameraHeading(List<double> gravity, List<double> field) {
  final ax = gravity[0], ay = gravity[1], az = gravity[2];
  final ex = field[0], ey = field[1], ez = field[2];
  // East = field × gravity; north = gravity × east (as Android does it).
  var hx = ey * az - ez * ay, hy = ez * ax - ex * az, hz = ex * ay - ey * ax;
  final hn = math.sqrt(hx * hx + hy * hy + hz * hz);
  final an = math.sqrt(ax * ax + ay * ay + az * az);
  if (hn < 0.1 || an < 0.1) return null;
  hx /= hn;
  hy /= hn;
  hz /= hn;
  final gx = ax / an, gy = ay / an, gz = az / an;
  final my = gz * hx - gx * hz, mz = gx * hy - gy * hx;
  // The back camera looks along the phone's -z axis.
  double east = -hz, north = -mz;
  if (math.sqrt(east * east + north * north) < 0.35) {
    east = hy;
    north = my;
  }
  return (math.atan2(east, north) * 180 / math.pi + 360) % 360;
}

/// Where a spot in direction [bearing] goes across a camera view [width]
/// wide, when the camera faces [heading] and sees [fov] degrees across.
/// Null when it's outside the view.
double? markerX({
  required double bearing,
  required double heading,
  required double width,
  double fov = 60,
}) {
  final d = turnTo(bearing, heading);
  if (d.abs() > fov / 2) return null;
  return width / 2 + d / (fov / 2) * (width / 2);
}

/// How far to turn from [heading] to face [bearing], -180 to 180 degrees
/// (negative = turn left).
double turnTo(double bearing, double heading) {
  var d = (bearing - heading) % 360;
  if (d > 180) d -= 360;
  if (d < -180) d += 360;
  return d;
}
