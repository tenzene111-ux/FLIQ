import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/portals_api.dart';
import '../../core/models/portal.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import 'portal_card.dart';

/// Build a journey: your portals in the order people should go through
/// them, with an optional label for each step, and who can follow it.
class JourneyEditorScreen extends StatefulWidget {
  const JourneyEditorScreen({super.key, required this.portals, this.editing});

  final List<MyPortal> portals;
  final MyJourney? editing;

  @override
  State<JourneyEditorScreen> createState() => _JourneyEditorScreenState();
}

class _Step {
  _Step(this.portal, String? label)
    : label = TextEditingController(text: label ?? '');
  final MyPortal portal;
  final TextEditingController label;
}

class _JourneyEditorScreenState extends State<JourneyEditorScreen> {
  late final _api = context.read<FliqApi>();
  late final _title = TextEditingController(text: widget.editing?.title ?? '');
  late final _description = TextEditingController(
    text: widget.editing?.description ?? '',
  );
  late final _invited = TextEditingController(
    text: widget.editing?.invited.map((u) => '@$u').join(', ') ?? '',
  );
  late String _access = widget.editing?.access ?? 'everyone';
  late bool _onProfile = widget.editing?.onProfile ?? false;
  late final List<_Step> _steps = [
    for (final s in widget.editing?.steps ?? const <MyJourneyStep>[])
      if (widget.portals.any((p) => p.id == s.portalId))
        _Step(widget.portals.firstWhere((p) => p.id == s.portalId), s.label),
  ];
  bool _saving = false;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _invited.dispose();
    for (final s in _steps) {
      s.label.dispose();
    }
    super.dispose();
  }

  Future<void> _addStep() async {
    final left = widget.portals
        .where((p) => !_steps.any((s) => s.portal.id == p.id))
        .toList();
    if (left.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('All your portals are already in this journey.'),
        ),
      );
      return;
    }
    final picked = await showModalBottomSheet<MyPortal>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(c).height * 0.7,
          ),
          child: ListView.separated(
            padding: const EdgeInsets.all(16),
            shrinkWrap: true,
            itemCount: left.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, i) => PortalCard(
              key: Key('add_step_${left[i].code}'),
              portal: _cardOf(left[i]),
              onTap: () => Navigator.pop(c, left[i]),
              trailing: const Icon(Icons.add_rounded),
            ),
          ),
        ),
      ),
    );
    if (picked != null) setState(() => _steps.add(_Step(picked, null)));
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty || _steps.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Give it a title and add at least one step.'),
        ),
      );
      return;
    }
    final invited = [
      for (final n in _invited.text.split(RegExp(r'[\s,]+')))
        if (n.replaceFirst('@', '').trim().isNotEmpty)
          n.replaceFirst('@', '').trim(),
    ];
    setState(() => _saving = true);
    final body = <String, Object?>{
      'title': _title.text.trim(),
      'description': _description.text.trim().isEmpty
          ? null
          : _description.text.trim(),
      'access': _access,
      'invited': _access == 'invited' ? invited : <String>[],
      'onProfile': _onProfile,
      'steps': [
        for (final s in _steps)
          {
            'portalId': s.portal.id,
            if (s.label.text.trim().isNotEmpty) 'label': s.label.text.trim(),
          },
      ],
    };
    try {
      final saved = widget.editing != null
          ? await _api.updateJourney(widget.editing!.id, body)
          : await _api.createJourney(body);
      if (mounted) Navigator.of(context).pop(saved);
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.editing != null ? 'Edit journey' : 'New journey'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(FliqSizes.pad),
        children: [
          TextField(
            key: const Key('journey_title'),
            controller: _title,
            maxLength: 80,
            decoration: const InputDecoration(
              labelText: 'Title',
              hintText: 'Start with me',
            ),
          ),
          TextField(
            key: const Key('journey_description'),
            controller: _description,
            maxLength: 300,
            decoration: const InputDecoration(
              labelText: 'What it is (optional)',
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                'Steps (${_steps.length})',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              TextButton.icon(
                key: const Key('journey_add_step'),
                onPressed: _addStep,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add a portal'),
              ),
            ],
          ),
          if (_steps.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'Add your portals in the order people should go through them. Drag to reorder.',
                style: TextStyle(color: FliqColors.muted),
              ),
            ),
          ReorderableListView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            onReorder: (from, to) => setState(() {
              if (to > from) to -= 1;
              _steps.insert(to, _steps.removeAt(from));
            }),
            children: [
              for (var i = 0; i < _steps.length; i++)
                Padding(
                  key: ValueKey(_steps[i].portal.id),
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Column(
                    children: [
                      PortalCard(
                        portal: _cardOf(_steps[i].portal),
                        step: 'Step ${i + 1}',
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              key: Key('remove_step_$i'),
                              tooltip: 'Remove',
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.close_rounded, size: 18),
                              onPressed: () => setState(
                                () => _steps.removeAt(i).label.dispose(),
                              ),
                            ),
                            ReorderableDragStartListener(
                              index: i,
                              child: const Icon(
                                Icons.drag_handle_rounded,
                                color: FliqColors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      TextField(
                        controller: _steps[i].label,
                        maxLength: 60,
                        decoration: const InputDecoration(
                          isDense: true,
                          hintText: 'Label for this step (optional)',
                          counterText: '',
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const Divider(height: 28),
          const Text(
            'Who can follow it',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          RadioGroup<String>(
            groupValue: _access,
            onChanged: (v) => setState(() => _access = v ?? _access),
            child: Column(
              children: [
                for (final e in accessLabels.entries)
                  RadioListTile<String>(
                    key: Key('jaccess_${e.key}'),
                    value: e.key,
                    title: Text(e.value),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                  ),
              ],
            ),
          ),
          if (_access == 'invited')
            TextField(
              key: const Key('journey_invited'),
              controller: _invited,
              decoration: const InputDecoration(
                labelText: 'Invite',
                hintText: '@maya, @noah',
              ),
            ),
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(
              'People following the journey can open each step, but each video, group or capsule keeps its own rules.',
              style: TextStyle(color: FliqColors.muted2, fontSize: 12),
            ),
          ),
          SwitchListTile(
            key: const Key('journey_on_profile'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Show on my profile'),
            value: _onProfile,
            onChanged: (v) => setState(() => _onProfile = v),
          ),
          const SizedBox(height: 16),
          GradientButton(
            key: const Key('journey_save'),
            label: widget.editing != null ? 'Save' : 'Make journey',
            loading: _saving,
            onPressed: _save,
          ),
        ],
      ),
    );
  }
}

PortalCardData _cardOf(MyPortal p) => PortalCardData(
  code: p.code,
  kind: p.kind,
  title: p.title,
  note: p.note,
  url: p.link,
  canOpen: p.problem == null,
  action: 'open',
  reason: p.problem,
  target: p.target,
);
