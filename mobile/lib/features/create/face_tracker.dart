import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:provider/provider.dart';

import 'face_fx.dart';

/// Finds the main face in camera frames, on the phone. Tests swap in a fake.
abstract class FaceTracker {
  /// The biggest face in [image] at time [t], or a "no face" point. Null if
  /// the frame couldn't be read.
  Future<FacePoint?> detect(
    CameraImage image,
    CameraDescription camera,
    double t,
  );

  Future<void> close();
}

/// Makes a [FaceTracker]: from a Provider in tests, ML Kit on phones.
FaceTracker faceTrackerOf(BuildContext context) {
  try {
    return Provider.of<FaceTracker Function()>(context, listen: false)();
  } catch (_) {
    return MlKitFaceTracker();
  }
}

/// The frame format ML Kit reads on each platform.
ImageFormatGroup get faceFrameFormat =>
    Platform.isIOS ? ImageFormatGroup.bgra8888 : ImageFormatGroup.nv21;

class MlKitFaceTracker implements FaceTracker {
  FaceDetector? _detector;

  FaceDetector get _faces => _detector ??= FaceDetector(
    options: FaceDetectorOptions(
      performanceMode: FaceDetectorMode.fast,
      minFaceSize: 0.15,
    ),
  );

  @override
  Future<FacePoint?> detect(
    CameraImage image,
    CameraDescription camera,
    double t,
  ) async {
    final rotation = InputImageRotationValue.fromRawValue(
      camera.sensorOrientation,
    );
    final format = InputImageFormatValue.fromRawValue(image.format.raw);
    if (rotation == null || format == null || image.planes.length != 1) {
      return null;
    }
    final plane = image.planes.first;
    final input = InputImage.fromBytes(
      bytes: plane.bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: plane.bytesPerRow,
      ),
    );
    final faces = await _faces.processImage(input);
    if (faces.isEmpty) return FacePoint.none(t);
    final face = faces.reduce(
      (a, b) =>
          a.boundingBox.width * a.boundingBox.height >=
              b.boundingBox.width * b.boundingBox.height
          ? a
          : b,
    );
    // The face's box is in the upright picture.
    final sideways =
        rotation == InputImageRotation.rotation90deg ||
        rotation == InputImageRotation.rotation270deg;
    final w = sideways ? image.height.toDouble() : image.width.toDouble();
    final h = sideways ? image.width.toDouble() : image.height.toDouble();
    final box = face.boundingBox;
    return FacePoint(
      t: t,
      cx: box.center.dx / w,
      cy: box.center.dy / h,
      w: box.width / w,
      h: box.height / h,
    );
  }

  @override
  Future<void> close() async {
    await _detector?.close();
    _detector = null;
  }
}
