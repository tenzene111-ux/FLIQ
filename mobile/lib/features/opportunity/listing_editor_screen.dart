import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/opportunity_api.dart';
import '../../core/models/opportunity.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import 'opportunity_widgets.dart';

/// Post or edit a brand deal, creative project or service. Pops with the code.
class ListingEditorScreen extends StatefulWidget {
  const ListingEditorScreen({super.key, this.existing});
  final Listing? existing;

  @override
  State<ListingEditorScreen> createState() => _ListingEditorScreenState();
}

class _ListingEditorScreenState extends State<ListingEditorScreen> {
  late final Listing? e = widget.existing;
  late String _kind = e?.kind ?? 'brand';
  late final _title = TextEditingController(text: e?.title ?? '');
  late final _description = TextEditingController(text: e?.description ?? '');
  late String _category = e?.category ?? 'Content creation';
  late final _skills = TextEditingController(text: e?.skills.join(', ') ?? '');
  late final _budget = TextEditingController(
    text: e == null || e!.budgetCoins == 0 ? '' : '${e!.budgetCoins}',
  );
  late bool _remote = e?.remote ?? true;
  late final _location = TextEditingController(text: e?.location ?? '');
  late final _max = TextEditingController(
    text: e?.maxApplicants == null ? '' : '${e!.maxApplicants}',
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_title, _description, _skills, _budget, _location, _max]) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, Object?> _body() => {
    if (e == null) 'kind': _kind,
    'title': _title.text.trim(),
    'description': _description.text.trim(),
    'category': _category,
    'skills': _skills.text
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(),
    'budgetCoins': int.tryParse(_budget.text) ?? 0,
    'remote': _remote,
    'location': _remote || _location.text.trim().isEmpty
        ? null
        : _location.text.trim(),
    'maxApplicants': int.tryParse(_max.text),
  };

  Future<void> _save() async {
    if (_title.text.trim().length < 4) {
      setState(() => _error = 'Give it a title (at least 4 letters).');
      return;
    }
    if (_description.text.trim().length < 20) {
      setState(() => _error = 'Describe it in at least 20 letters.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final api = context.read<FliqApi>();
    try {
      final l = e == null
          ? await api.createListing(_body())
          : await api.updateListing(e!.code, _body());
      if (mounted) Navigator.pop(context, l.code);
    } catch (err) {
      if (mounted) setState(() => _error = errorText(err));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = _kind == 'service';
    return Scaffold(
      backgroundColor: FliqColors.background,
      appBar: AppBar(
        backgroundColor: FliqColors.background,
        title: Text(e == null ? 'Post an opportunity' : 'Edit listing'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: [
          if (e == null) ...[
            const Text(
              'What is it?',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              key: const Key('opp_kind'),
              segments: const [
                ButtonSegment(value: 'brand', label: Text('Brand deal')),
                ButtonSegment(value: 'project', label: Text('Project')),
                ButtonSegment(value: 'service', label: Text('My service')),
              ],
              selected: {_kind},
              onSelectionChanged: (s) => setState(() => _kind = s.first),
            ),
            const SizedBox(height: 6),
            Text(switch (_kind) {
              'brand' => 'A brand looking for creators to make content.',
              'project' => 'A creative project looking for people to help.',
              _ => 'Offer a skill people can book you for.',
            }, style: const TextStyle(color: FliqColors.muted, fontSize: 12)),
            const SizedBox(height: 12),
          ],
          TextField(
            key: const Key('opp_title_field'),
            controller: _title,
            maxLength: 100,
            decoration: InputDecoration(
              labelText: service ? 'What you offer' : 'Title',
            ),
          ),
          TextField(
            key: const Key('opp_description_field'),
            controller: _description,
            minLines: 3,
            maxLines: 8,
            maxLength: 4000,
            decoration: const InputDecoration(
              labelText: 'Details: what, when, what you deliver',
            ),
          ),
          DropdownButtonFormField<String>(
            key: const Key('opp_category'),
            initialValue: _category,
            decoration: const InputDecoration(labelText: 'Category'),
            items: [
              for (final c in opportunityCategories)
                DropdownMenuItem(value: c, child: Text(c)),
            ],
            onChanged: (v) => setState(() => _category = v ?? _category),
          ),
          TextField(
            key: const Key('opp_skills_field'),
            controller: _skills,
            decoration: const InputDecoration(
              labelText: 'Skills (comma separated)',
              hintText: 'Video editing, Captions',
            ),
          ),
          TextField(
            key: const Key('opp_budget_field'),
            controller: _budget,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              labelText: service
                  ? 'Starting price (coins)'
                  : 'Budget (coins, leave empty to agree later)',
              helperText: '100 coins ≈ \$1. Paid through FLIQ, held until each part is approved.',
            ),
          ),
          SwitchListTile(
            key: const Key('opp_remote'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Remote'),
            value: _remote,
            onChanged: (v) => setState(() => _remote = v),
          ),
          if (!_remote)
            TextField(
              key: const Key('opp_location_field'),
              controller: _location,
              maxLength: 80,
              decoration: const InputDecoration(labelText: 'City or area'),
            ),
          if (!service)
            TextField(
              key: const Key('opp_max_field'),
              controller: _max,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'Most applications to take (optional)',
              ),
            ),
          const SizedBox(height: 16),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                _error!,
                style: const TextStyle(color: FliqColors.danger),
              ),
            ),
          GradientButton(
            key: const Key('opp_save'),
            loading: _saving,
            label: e == null ? 'Post' : 'Save',
            onPressed: _save,
          ),
          const SizedBox(height: 8),
          const Text(
            "Don't ask for fees, gift cards or payments outside FLIQ, or share phone numbers and emails. Listings like that wait for a check.",
            style: TextStyle(fontSize: 12, color: FliqColors.muted),
          ),
        ],
      ),
    );
  }
}
