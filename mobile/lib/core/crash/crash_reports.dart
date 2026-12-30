import 'dart:async';
import 'dart:ui';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';

import '../push/push_messaging.dart' show FirebaseConfig;

/// Sends crashes and uncaught errors to Firebase Crashlytics, so we can see
/// when the app breaks on someone's phone. Only in release builds that have
/// Firebase settings; anything going wrong here never stops the app opening.
Future<void> startCrashReports() async {
  if (!kReleaseMode) return;
  final options = FirebaseConfig.current();
  if (options == null) return;
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(options: options)
          .timeout(const Duration(seconds: 5));
    }
    final crashlytics = FirebaseCrashlytics.instance;
    await crashlytics.setCrashlyticsCollectionEnabled(true);
    FlutterError.onError = crashlytics.recordFlutterFatalError;
    PlatformDispatcher.instance.onError = (error, stack) {
      crashlytics.recordError(error, stack, fatal: true);
      return true;
    };
  } catch (_) {
    // No crash reports this run; the app still works.
  }
}
