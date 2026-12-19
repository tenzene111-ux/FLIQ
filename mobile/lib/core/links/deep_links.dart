import 'dart:async';

import 'package:app_links/app_links.dart';

/// Where a shared FLIQ link points inside the app.
sealed class LinkTarget {
  const LinkTarget();
}

class VideoLink extends LinkTarget {
  const VideoLink(this.videoId);
  final String videoId;
}

class ProfileLink extends LinkTarget {
  const ProfileLink(this.username);
  final String username;
}

const _hosts = {'fliqapp.app', 'www.fliqapp.app', 'fliq-beta.vercel.app'};
final _id = RegExp(r'^[A-Za-z0-9_.-]{1,64}$');

/// Reads a link like https://fliqapp.app/video/abc or /profile/name (also
/// /@name). Anything else returns null.
LinkTarget? parseFliqLink(Uri uri) {
  final web = uri.scheme == 'https' || uri.scheme == 'http';
  if (web && !_hosts.contains(uri.host.toLowerCase())) return null;
  if (!web && uri.scheme != 'fliq') return null;
  // fliq://video/abc puts "video" in the host.
  final parts = [
    if (!web && uri.host.isNotEmpty) uri.host,
    ...uri.pathSegments.where((s) => s.isNotEmpty),
  ];
  if (parts.length == 1 && parts[0].startsWith('@')) {
    final name = parts[0].substring(1);
    return _id.hasMatch(name) ? ProfileLink(name) : null;
  }
  if (parts.length != 2 || !_id.hasMatch(parts[1])) return null;
  return switch (parts[0]) {
    'video' => VideoLink(parts[1]),
    'profile' => ProfileLink(parts[1]),
    _ => null,
  };
}

/// Links that open the app: the one it was started with, then any later.
abstract class DeepLinks {
  Future<Uri?> initial();
  Stream<Uri> get links;
}

class AppDeepLinks implements DeepLinks {
  AppDeepLinks() : _links = AppLinks();
  final AppLinks _links;

  @override
  Future<Uri?> initial() => _links.getInitialLink();

  @override
  Stream<Uri> get links => _links.uriLinkStream;
}
