import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

/// What a tapped push asks the app to open.
class PushTap {
  const PushTap(this.data, {this.title});
  final Map<String, dynamic> data;
  final String? title;

  String? get conversationId =>
      data['kind'] == 'message' ? data['conversationId'] as String? : null;

  /// Set when a FLIQ FUTURE time capsule just opened.
  String? get capsuleId => data['capsuleId'] as String?;

  /// Set when the push is a FLIQ DNA update about this video.
  String? get dnaVideoId => data['dnaVideoId'] as String?;
  bool get isProof => data['type'] == 'proof';
  bool get isFamily => data['type'] == 'family';
  String? get coProjectId => data['coProjectId'] as String?;

  /// Set when the push is a call ringing.
  String? get callId => data['callId'] as String?;
}

/// The phone's push service. Swapped for a fake (or left out) in tests.
abstract class PushMessaging {
  /// Asks permission and returns this phone's push token (null if refused).
  Future<String?> start();

  /// A new token for this phone (Firebase rotates them now and then).
  Stream<String> get tokenRefresh;

  /// Pushes the person tapped, including the one that opened the app.
  Stream<PushTap> get taps;

  /// 'android' or 'ios'.
  String get platform;
}

/// Firebase settings (project "fliq-b355e"; values from google-services.json,
/// which aren't secret: they ship inside every app). Override at build time:
///   --dart-define=FIREBASE_PROJECT_ID=... --dart-define=FIREBASE_SENDER_ID=...
///   --dart-define=FIREBASE_API_KEY=... --dart-define=FIREBASE_ANDROID_APP_ID=...
///   --dart-define=FIREBASE_IOS_APP_ID=...
/// Push is off where an app id is missing (iPhone until FIREBASE_IOS_APP_ID is set).
class FirebaseConfig {
  static const projectId = String.fromEnvironment(
    'FIREBASE_PROJECT_ID',
    defaultValue: 'fliq-b355e',
  );
  static const senderId = String.fromEnvironment(
    'FIREBASE_SENDER_ID',
    defaultValue: '819655946736',
  );
  static const apiKey = String.fromEnvironment(
    'FIREBASE_API_KEY',
    defaultValue: 'AIzaSyC86vvqtIZQR_9awPk1YiEFmlDKn18nJXw',
  );
  static const androidAppId = String.fromEnvironment(
    'FIREBASE_ANDROID_APP_ID',
    defaultValue: '1:819655946736:android:d98c87854547c1649b2d35',
  );
  static const iosAppId = String.fromEnvironment('FIREBASE_IOS_APP_ID');
  static const iosApiKey = String.fromEnvironment('FIREBASE_IOS_API_KEY');

  static FirebaseOptions? current() {
    if (kIsWeb || projectId.isEmpty || senderId.isEmpty || apiKey.isEmpty) {
      return null;
    }
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    final appId = ios ? iosAppId : androidAppId;
    if (appId.isEmpty) return null;
    return FirebaseOptions(
      apiKey: ios && iosApiKey.isNotEmpty ? iosApiKey : apiKey,
      appId: appId,
      messagingSenderId: senderId,
      projectId: projectId,
      iosBundleId: ios ? 'com.fliq.fliqMobile' : null,
    );
  }
}

/// The real thing, through Firebase Cloud Messaging.
class FirebasePushMessaging implements PushMessaging {
  FirebasePushMessaging._(this._options);

  /// Null when this build has no Firebase settings.
  static FirebasePushMessaging? ifConfigured() {
    final options = FirebaseConfig.current();
    return options == null ? null : FirebasePushMessaging._(options);
  }

  final FirebaseOptions _options;
  final _taps = StreamController<PushTap>.broadcast();
  bool _listening = false;

  @override
  String get platform =>
      defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';

  @override
  Stream<String> get tokenRefresh => FirebaseMessaging.instance.onTokenRefresh;

  @override
  Stream<PushTap> get taps => _taps.stream;

  @override
  Future<String?> start() async {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(options: _options);
    }
    final messaging = FirebaseMessaging.instance;
    final settings = await messaging.requestPermission();
    if (settings.authorizationStatus == AuthorizationStatus.denied) {
      return null;
    }
    if (!_listening) {
      _listening = true;
      FirebaseMessaging.onMessageOpenedApp.listen(
        (m) => _taps.add(PushTap(m.data, title: m.notification?.title)),
      );
      final first = await messaging.getInitialMessage();
      if (first != null) {
        // Let the home screen build first, then open what was tapped.
        Future<void>.delayed(
          const Duration(milliseconds: 300),
          () =>
              _taps.add(PushTap(first.data, title: first.notification?.title)),
        );
      }
    }
    return messaging.getToken();
  }
}
