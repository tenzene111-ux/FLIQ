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

/// A FLIQ PORTALS link: fliqapp.app/p/<code> (?k=secret, ?j=journey).
class PortalLink extends LinkTarget {
  const PortalLink(this.code, {this.key, this.journey});
  final String code;
  final String? key;
  final String? journey;
}

/// A creator's journey: fliqapp.app/j/<code> (?k=secret).
class JourneyLink extends LinkTarget {
  const JourneyLink(this.code, {this.key});
  final String code;
  final String? key;
}

/// A FLIQ EVENTVERSE event: fliqapp.app/e/<code> (?k=secret).
class EventLink extends LinkTarget {
  const EventLink(this.code, {this.key});
  final String code;
  final String? key;
}

/// A FLIQ OPPORTUNITY listing: fliqapp.app/o/<code>.
class OpportunityLink extends LinkTarget {
  const OpportunityLink(this.code);
  final String code;
}

/// A FLIQ DREAM story: fliqapp.app/d/<code> (?k=secret).
class DreamLink extends LinkTarget {
  const DreamLink(this.code, {this.key});
  final String code;
  final String? key;
}

const _hosts = {'fliqapp.app', 'www.fliqapp.app', 'fliq-beta.vercel.app'};
final _id = RegExp(r'^[A-Za-z0-9_.-]{1,64}$');

/// Reads a link like https://fliqapp.app/video/abc or /profile/name (also
/// /@name), or a portal (/p/CODE) or journey (/j/CODE). Anything else
/// returns null.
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
  String? q(String name) {
    final v = uri.queryParameters[name];
    return v == null || v.isEmpty || !_id.hasMatch(v) ? null : v;
  }

  return switch (parts[0]) {
    'video' => VideoLink(parts[1]),
    'profile' => ProfileLink(parts[1]),
    'p' => PortalLink(parts[1].toUpperCase(), key: q('k'), journey: q('j')),
    'j' => JourneyLink(parts[1].toUpperCase(), key: q('k')),
    'e' => EventLink(parts[1].toUpperCase(), key: q('k')),
    'o' => OpportunityLink(parts[1].toUpperCase()),
    'd' => DreamLink(parts[1].toUpperCase(), key: q('k')),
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
