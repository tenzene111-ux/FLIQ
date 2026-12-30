import '../events/event_screen.dart';
import '../dream/dream_screen.dart';
import '../opportunity/listing_screen.dart';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/links/deep_links.dart';
import '../../core/networking/api_exception.dart';
import '../feed/video_pager_screen.dart';
import '../portals/journey_screen.dart';
import '../portals/portal_screen.dart';
import '../profile/profile_screen.dart';

/// Opens a FLIQ link (video, profile, portal or journey) inside the app. False if [uri]
/// isn't one.
Future<bool> openFliqLink(BuildContext context, Uri uri) async {
  final target = parseFliqLink(uri);
  if (target == null) return false;
  final nav = Navigator.of(context);
  switch (target) {
    case ProfileLink(:final username):
      await nav.push(
        MaterialPageRoute<void>(
          builder: (_) => ProfileScreen(username: username),
        ),
      );
    case PortalLink(:final code, :final key, :final journey):
      await nav.push(
        MaterialPageRoute<void>(
          builder: (_) =>
              PortalScreen(code: code, linkKey: key, journey: journey),
        ),
      );
    case JourneyLink(:final code, :final key):
      await nav.push(
        MaterialPageRoute<void>(
          builder: (_) => JourneyScreen(code: code, linkKey: key),
        ),
      );
    case EventLink(:final code, :final key):
      await nav.push(
        MaterialPageRoute<void>(
          builder: (_) => EventScreen(code: code, linkKey: key),
        ),
      );
    case DreamLink(:final code, :final key):
      await nav.push(
        MaterialPageRoute<void>(
          builder: (_) => DreamScreen(code: code, linkKey: key),
        ),
      );
    case OpportunityLink(:final code):
      await nav.push(
        MaterialPageRoute<void>(builder: (_) => ListingScreen(code: code)),
      );
    case VideoLink(:final videoId):
      final messenger = ScaffoldMessenger.of(context);
      try {
        final video = await context.read<FliqApi>().video(videoId);
        if (context.mounted) await openVideoPager(context, [video], 0);
      } on ApiException catch (e) {
        messenger.showSnackBar(SnackBar(content: Text(e.message)));
      }
  }
  return true;
}
