/// Build-time configuration.
///
/// The app talks to the same FLIQ server as the website. Point it at
/// another deployment with:
///   flutter run --dart-define=FLIQ_URL=https://your-site.vercel.app
/// API calls go to the FLIQ API on AWS Mumbai by default (it answers what it
/// has taken over and passes everything else to the website). To talk to the
/// website's own /api instead, build with:
///   --dart-define=FLIQ_API_URL=
/// (The Android emulator reaches a server on your computer at
/// http://10.0.2.2:3000; the iOS simulator can use http://localhost:3000.)
class AppConfig {
  AppConfig._();

  static const String siteUrl = String.fromEnvironment(
    'FLIQ_URL',
    defaultValue: 'https://fliq-beta.vercel.app',
  );

  /// The FLIQ API server. Empty means "use the website's own /api".
  static const String apiUrl = String.fromEnvironment(
    'FLIQ_API_URL',
    defaultValue:
        'https://fl-4cb9b248810a417dab67ad4585fd196e.ecs.ap-south-1.on.aws',
  );

  /// API routes live under /api, on the API server when one is set,
  /// otherwise on the website. Pictures, videos and share links always come
  /// from the website (see [mediaUrl]).
  static String get apiBaseUrl =>
      '${(apiUrl.isNotEmpty ? apiUrl : siteUrl).replaceAll(RegExp(r'/$'), '')}/api';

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
