import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/opportunity_api.dart';
import '../../core/models/opportunity.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import 'opportunity_widgets.dart';

/// "Open to opportunities": what brands and clients can match you on.
class MarketProfileScreen extends StatefulWidget {
  const MarketProfileScreen({super.key});

  @override
  State<MarketProfileScreen> createState() => _MarketProfileScreenState();
}

class _MarketProfileScreenState extends State<MarketProfileScreen> {
  late final FliqApi _api = context.read<FliqApi>();
  MarketProfile? _p;
  bool _open = false;
  final _headline = TextEditingController();
  final _skills = TextEditingController();
  final _rate = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _api.marketProfile().then(
      (p) {
        if (!mounted) return;
        setState(() {
          _p = p;
          _open = p.openToWork;
          _headline.text = p.headline ?? '';
          _skills.text = p.skills.join(', ');
          _rate.text = p.rateNote ?? '';
        });
      },
      onError: (Object e) {
        if (mounted) setState(() => _error = errorText(e));
      },
    );
  }

  @override
  void dispose() {
    _headline.dispose();
    _skills.dispose();
    _rate.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final p = await _api.saveMarketProfile({
        'openToWork': _open,
        'headline': _headline.text.trim().isEmpty
            ? null
            : _headline.text.trim(),
        'skills': [
          for (final s in _skills.text.split(','))
            if (s.trim().isNotEmpty) s.trim(),
        ],
        'rateNote': _rate.text.trim().isEmpty ? null : _rate.text.trim(),
      });
      if (!mounted) return;
      setState(() => _p = p);
      say(
        context,
        _open
            ? 'Saved. You can now be matched to listings.'
            : 'Saved. You won\'t be suggested to brands.',
      );
    } catch (e) {
      if (mounted) say(context, errorText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    return Scaffold(
      backgroundColor: FliqColors.background,
      appBar: AppBar(
        backgroundColor: FliqColors.background,
        title: const Text('Work profile'),
      ),
      body: p == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Text(_error!),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
              children: [
                SwitchListTile(
                  key: const Key('opp_open_to_work'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Open to opportunities'),
                  subtitle: const Text(
                    'Brands and clients can find you and invite you to apply. Off by default.',
                  ),
                  value: _open,
                  onChanged: (v) => setState(() => _open = v),
                ),
                TextField(
                  key: const Key('opp_headline_field'),
                  controller: _headline,
                  maxLength: 100,
                  decoration: const InputDecoration(
                    labelText: 'Headline, e.g. "Travel videos and editing"',
                  ),
                ),
                TextField(
                  key: const Key('opp_profile_skills'),
                  controller: _skills,
                  decoration: const InputDecoration(
                    labelText: 'Skills, separated by commas',
                  ),
                ),
                TextField(
                  key: const Key('opp_rate_field'),
                  controller: _rate,
                  maxLength: 200,
                  decoration: const InputDecoration(
                    labelText: 'Rates or availability (optional)',
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Verified skills',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                if (p.verifiedSkills.isEmpty)
                  const Text(
                    'None yet. Skills verified in FLIQ PROOF (Settings → Credentials) rank you higher in matches.',
                    style: TextStyle(fontSize: 12, color: FliqColors.muted),
                  )
                else
                  SkillChips(const [], verified: p.verifiedSkills),
                const SizedBox(height: 12),
                Text(
                  'FLIQ keeps ${p.commissionPct}% of each paid milestone. The rest arrives as diamonds you can cash out.',
                  style: const TextStyle(fontSize: 12, color: FliqColors.muted),
                ),
                const SizedBox(height: 16),
                GradientButton(
                  key: const Key('opp_profile_save'),
                  label: 'Save',
                  loading: _saving,
                  onPressed: _save,
                ),
              ],
            ),
    );
  }
}
