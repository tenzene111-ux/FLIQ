/// Build-time configuration.
///
/// The app talks to the same FLIQ server as the website. Point it at
/// another deployment with:
///   flutter run --dart-define=FLIQ_URL=https://your-site.vercel.app
/// (The Android emulator reaches a server on your computer at
/// http://10.0.2.2:3000; the iOS simulator can use http://localhost:3000.)
class AppConfig {
  AppConfig._();

  static const String siteUrl = String.fromEnvironment(
    'FLIQ_URL',
    defaultValue: 'https://fliq-beta.vercel.app',
  );

  /// API routes live under /api on the same server.
  static String get apiBaseUrl =>
      '${siteUrl.replaceAll(RegExp(r'/$'), '')}/api';

  /// Media paths like "/uploads/x.mp4" become full URLs on the site.
  static String? mediaUrl(String? path) {
    if (path == null || path.isEmpty) return null;
    if (path.startsWith('http://') ||
        path.startsWith('https://') ||
        path.startsWith('data:'))
      return path;
    return Uri.parse(siteUrl).resolve(path).toString();
  }
}
