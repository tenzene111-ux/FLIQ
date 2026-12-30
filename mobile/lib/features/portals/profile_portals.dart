import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/portals_api.dart';
import '../../core/models/portal.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import 'journey_screen.dart';
import 'portal_card.dart';
import 'portal_nav.dart';

/// The portals and journeys a creator shows on their profile (only the ones
/// this viewer may open). Hidden when there are none.
class ProfilePortals extends StatefulWidget {
  const ProfilePortals({super.key, required this.username});
  final String username;

  @override
  State<ProfilePortals> createState() => _ProfilePortalsState();
}

class _ProfilePortalsState extends State<ProfilePortals> {
  List<PortalCardData> _portals = const [];
  List<JourneyBrief> _journeys = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<FliqApi>().portalsOnProfile(widget.username);
      if (mounted) {
        setState(() => (_portals = r.portals, _journeys = r.journeys));
      }
    } on ApiException {
      // Not worth an error on someone's profile: just leave it out.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_portals.isEmpty && _journeys.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const Key('profile_portals'),
      padding: const EdgeInsets.only(top: 14),
      child: SizedBox(
        height: 64,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            for (final j in _journeys)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ActionChip(
                  key: Key('profile_journey_${j.code}'),
                  avatar: const Icon(
                    Icons.route_rounded,
                    size: 18,
                    color: FliqColors.magenta,
                  ),
                  label: Text('${j.title} · ${j.steps} steps'),
                  backgroundColor: FliqColors.surface2,
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => JourneyScreen(code: j.code),
                    ),
                  ),
                ),
              ),
            for (final p in _portals)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: SizedBox(
                  width: 250,
                  child: PortalCard(
                    portal: p,
                    compact: true,
                    onTap: () => goThroughPortal(
                      context,
                      p.code,
                      fromKind: 'profile',
                      fromId: widget.username,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
