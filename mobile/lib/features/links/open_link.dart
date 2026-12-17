import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/links/deep_links.dart';
import '../../core/networking/api_exception.dart';
import '../feed/video_pager_screen.dart';
import '../profile/profile_screen.dart';

/// Opens a FLIQ link (video or profile) inside the app. False if [uri]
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
