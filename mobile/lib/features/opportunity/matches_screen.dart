import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/opportunity_api.dart';
import '../../core/models/opportunity.dart';
import '../../core/ui/fliq_theme.dart';
import '../feed/format.dart';
import 'opportunity_widgets.dart';

/// Creators who are open to work and fit a listing, with the reasons.
class MatchesScreen extends StatefulWidget {
  const MatchesScreen({super.key, required this.listing});
  final Listing listing;

  @override
  State<MatchesScreen> createState() => _MatchesScreenState();
}

class _MatchesScreenState extends State<MatchesScreen> {
  late final FliqApi _api = context.read<FliqApi>();
  List<CreatorMatch>? _matches;
  String? _error;
  final Set<String> _invited = {};

  @override
  void initState() {
    super.initState();
    _api
        .matchesFor(widget.listing.code)
        .then(
          (m) {
            if (mounted) setState(() => _matches = m);
          },
          onError: (Object e) {
            if (mounted) setState(() => _error = errorText(e));
          },
        );
  }

  Future<void> _invite(CreatorMatch m) async {
    try {
      await _api.inviteToApply(widget.listing.code, m.user.username);
      if (mounted) {
        setState(() => _invited.add(m.user.username));
        say(context, 'Invited @${m.user.username} to apply.');
      }
    } catch (e) {
      if (mounted) say(context, errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _matches;
    return Scaffold(
      backgroundColor: FliqColors.background,
      appBar: AppBar(
        backgroundColor: FliqColors.background,
        title: const Text('Creators who fit'),
      ),
      body: list == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Text(_error!),
            )
          : list.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'No creators open to work match this yet. Add skills to your listing to find more.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: FliqColors.muted),
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Only creators who turned on "Open to opportunities" are shown. Ranked by verified skills, skills and how similar their profile is to your listing.',
                    style: TextStyle(fontSize: 12, color: FliqColors.muted),
                  ),
                ),
                for (final m in list)
                  Card(
                    key: Key('opp_match_${m.user.username}'),
                    color: FliqColors.surface2,
                    margin: const EdgeInsets.only(bottom: 10),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Avatar(
                                url: m.user.avatarUrl,
                                name: m.user.displayName,
                                size: 36,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      m.user.displayName,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    if (m.headline != null)
                                      Text(
                                        m.headline!,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: FliqColors.muted,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              if (m.applied)
                                const Pill('Applied', color: FliqColors.success)
                              else
                                FilledButton(
                                  key: Key('opp_invite_${m.user.username}'),
                                  onPressed: _invited.contains(m.user.username)
                                      ? null
                                      : () => _invite(m),
                                  child: Text(
                                    _invited.contains(m.user.username)
                                        ? 'Invited'
                                        : 'Invite',
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          for (final w in m.why)
                            Row(
                              children: [
                                const Icon(
                                  Icons.auto_awesome,
                                  size: 14,
                                  color: FliqColors.magenta,
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    w,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
