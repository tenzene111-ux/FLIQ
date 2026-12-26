import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/opportunity_api.dart';
import '../../core/models/opportunity.dart';
import '../../core/networking/api_exception.dart';
import 'listing_screen.dart';

/// A creator's open listings (brand deals, projects, services) on their
/// profile. Hidden when there are none.
class ProfileListings extends StatefulWidget {
  const ProfileListings({super.key, required this.username});
  final String username;

  @override
  State<ProfileListings> createState() => _ProfileListingsState();
}

class _ProfileListingsState extends State<ProfileListings> {
  List<Listing> _listings = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<FliqApi>().listingsOf(widget.username);
      if (mounted) setState(() => _listings = r);
    } on ApiException {
      // Leave it out rather than show an error on someone's profile.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_listings.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const Key('profile_listings'),
      padding: const EdgeInsets.only(top: 14),
      child: SizedBox(
        height: 40,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            for (final l in _listings)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ActionChip(
                  key: Key('profile_listing_${l.code}'),
                  avatar: Icon(
                    l.isService
                        ? Icons.design_services_outlined
                        : Icons.handshake_outlined,
                    size: 18,
                  ),
                  label: Text('${l.kindLabel} · ${l.title}'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ListingScreen(code: l.code),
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
