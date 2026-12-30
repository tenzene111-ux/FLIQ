import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/opportunity_api.dart';
import '../../core/models/opportunity.dart';
import '../../core/ui/fliq_theme.dart';
import '../feed/format.dart';
import '../inbox/chat_screen.dart';
import 'contract_editor_screen.dart';
import 'contract_screen.dart';
import 'opportunity_widgets.dart';

/// The owner's view of who applied (or booked a service).
class ApplicationsScreen extends StatefulWidget {
  const ApplicationsScreen({super.key, required this.listing});
  final Listing listing;

  @override
  State<ApplicationsScreen> createState() => _ApplicationsScreenState();
}

class _ApplicationsScreenState extends State<ApplicationsScreen> {
  late final FliqApi _api = context.read<FliqApi>();
  List<Application>? _apps;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await _api.applicationsFor(widget.listing.code);
      if (mounted) setState(() => _apps = r);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    }
  }

  Future<void> _status(Application a, String status) async {
    try {
      await _api.setApplicationStatus(a.id, status);
      await _load();
    } catch (e) {
      if (mounted) say(context, errorText(e));
    }
  }

  Future<void> _chat(Application a) async {
    try {
      final id = await _api.applicationChat(a.id);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ChatScreen(
            conversationId: id,
            title: a.applicant?.displayName ?? 'Chat',
            username: a.applicant?.username,
            avatarUrl: a.applicant?.avatarUrl,
          ),
        ),
      );
    } catch (e) {
      if (mounted) say(context, errorText(e));
    }
  }

  Future<void> _offer(Application a) async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) =>
            ContractEditorScreen(listing: widget.listing, application: a),
      ),
    );
    if (code != null && mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => ContractScreen(code: code)),
      );
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final apps = _apps;
    return Scaffold(
      backgroundColor: FliqColors.background,
      appBar: AppBar(
        backgroundColor: FliqColors.background,
        title: Text(widget.listing.isService ? 'Bookings' : 'Applications'),
      ),
      body: apps == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Text(_error!),
            )
          : apps.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'Nobody yet. Try "Find creators who fit" on your listing.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: FliqColors.muted),
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [for (final a in apps) _card(a)],
              ),
            ),
    );
  }

  Widget _card(Application a) {
    final u = a.applicant;
    return Card(
      key: Key('opp_app_${a.id}'),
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
                  url: u?.avatarUrl,
                  name: u?.displayName ?? '?',
                  size: 36,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${u?.displayName ?? ''} · @${u?.username ?? ''}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                Pill(a.status, color: statusColor(a.status)),
              ],
            ),
            if (a.warning != null) ...[
              const SizedBox(height: 8),
              Container(
                key: Key('opp_app_warning_${a.id}'),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: FliqColors.danger.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      color: FliqColors.danger,
                      size: 18,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        a.warning!,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text(a.message),
            if (a.proposedCoins > 0) ...[
              const SizedBox(height: 6),
              Text(
                'Asks: ${coins(a.proposedCoins)}',
                style: const TextStyle(color: FliqColors.muted),
              ),
            ],
            if (a.verifiedSkills.isNotEmpty) ...[
              const SizedBox(height: 6),
              SkillChips(const [], verified: a.verifiedSkills),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                if (a.contractCode != null)
                  FilledButton(
                    key: Key('opp_app_contract_${a.id}'),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => ContractScreen(code: a.contractCode!),
                      ),
                    ),
                    child: Text(
                      'Contract · ${contractStatusLabel(a.contractStatus ?? '')}',
                    ),
                  )
                else if (a.status != 'declined')
                  FilledButton(
                    key: Key('opp_app_offer_${a.id}'),
                    onPressed: () => _offer(a),
                    child: const Text('Send contract'),
                  ),
                OutlinedButton(
                  key: Key('opp_app_chat_${a.id}'),
                  onPressed: () => _chat(a),
                  child: const Text('Message'),
                ),
                if (a.status == 'pending')
                  TextButton(
                    key: Key('opp_app_shortlist_${a.id}'),
                    onPressed: () => _status(a, 'shortlisted'),
                    child: const Text('Shortlist'),
                  ),
                if (a.status == 'pending' || a.status == 'shortlisted')
                  TextButton(
                    key: Key('opp_app_decline_${a.id}'),
                    onPressed: () => _status(a, 'declined'),
                    child: const Text('Decline'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
