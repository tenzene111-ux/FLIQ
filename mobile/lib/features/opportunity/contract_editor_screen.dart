import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/opportunity_api.dart';
import '../../core/models/opportunity.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import 'opportunity_widgets.dart';

class _Step {
  _Step({String title = '', String coins = ''})
    : title = TextEditingController(text: title),
      coins = TextEditingController(text: coins);
  final TextEditingController title;
  final TextEditingController coins;
}

/// Write a contract for an application: terms and paid milestones.
/// Pops with the contract code.
class ContractEditorScreen extends StatefulWidget {
  const ContractEditorScreen({
    super.key,
    required this.listing,
    required this.application,
  });
  final Listing listing;
  final Application application;

  @override
  State<ContractEditorScreen> createState() => _ContractEditorScreenState();
}

class _ContractEditorScreenState extends State<ContractEditorScreen> {
  late final _title = TextEditingController(text: widget.listing.title);
  final _terms = TextEditingController();
  late final List<_Step> _steps = widget.application.plan.isNotEmpty
      ? [
          for (final p in widget.application.plan)
            _Step(title: p.title, coins: p.coins > 0 ? '${p.coins}' : ''),
        ]
      : [
          _Step(
            title: 'Delivery',
            coins: () {
              final c = widget.application.proposedCoins > 0
                  ? widget.application.proposedCoins
                  : widget.listing.budgetCoins;
              return c > 0 ? '$c' : '';
            }(),
          ),
        ];
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _terms.dispose();
    for (final s in _steps) {
      s.title.dispose();
      s.coins.dispose();
    }
    super.dispose();
  }

  int get _total =>
      _steps.fold(0, (s, x) => s + (int.tryParse(x.coins.text) ?? 0));

  Future<void> _send() async {
    if (_terms.text.trim().length < 10) {
      setState(
        () => _error = 'Write what will be delivered (at least 10 letters).',
      );
      return;
    }
    if (_steps.any(
      (s) =>
          s.title.text.trim().isEmpty || (int.tryParse(s.coins.text) ?? 0) < 1,
    )) {
      setState(
        () => _error =
            'Each milestone needs a name and a price of at least 1 coin.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final c = await context.read<FliqApi>().proposeContract(
        applicationId: widget.application.id,
        title: _title.text.trim(),
        terms: _terms.text.trim(),
        milestones: [
          for (final s in _steps)
            {'title': s.title.text.trim(), 'coins': int.parse(s.coins.text)},
        ],
      );
      if (mounted) Navigator.pop(context, c.code);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: FliqColors.background,
      appBar: AppBar(
        backgroundColor: FliqColors.background,
        title: const Text('Contract'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: [
          Text(
            'With @${widget.application.applicant?.username ?? ''}',
            style: const TextStyle(color: FliqColors.muted),
          ),
          TextField(
            key: const Key('contract_title'),
            controller: _title,
            maxLength: 100,
            decoration: const InputDecoration(labelText: 'Title'),
          ),
          TextField(
            key: const Key('contract_terms'),
            controller: _terms,
            minLines: 3,
            maxLines: 8,
            maxLength: 4000,
            decoration: const InputDecoration(
              labelText: 'What will be delivered, when, how many changes',
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Milestones',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
          ),
          const Text(
            'Each part is paid separately. The client puts the coins in first; FLIQ holds them until the work is approved.',
            style: TextStyle(fontSize: 12, color: FliqColors.muted),
          ),
          for (var i = 0; i < _steps.length; i++)
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    key: Key('contract_step_title_$i'),
                    controller: _steps[i].title,
                    decoration: InputDecoration(labelText: 'Part ${i + 1}'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: TextField(
                    key: Key('contract_step_coins_$i'),
                    controller: _steps[i].coins,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(labelText: 'Coins'),
                  ),
                ),
                if (_steps.length > 1)
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() => _steps.removeAt(i)),
                  ),
              ],
            ),
          if (_steps.length < 10)
            TextButton.icon(
              key: const Key('contract_add_step'),
              icon: const Icon(Icons.add),
              label: const Text('Add a milestone'),
              onPressed: () => setState(() => _steps.add(_Step())),
            ),
          const SizedBox(height: 8),
          Text('Total: ${coins(_total)}', key: const Key('contract_total')),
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
            key: const Key('contract_send'),
            loading: _saving,
            label: 'Send contract',
            onPressed: _send,
          ),
        ],
      ),
    );
  }
}
