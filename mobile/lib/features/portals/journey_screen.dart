import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/portals_api.dart';
import '../../core/models/portal.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import 'portal_card.dart';
import 'portal_nav.dart';

/// A creator's journey: its portals in order, where you got to, and a
/// button to start or carry on.
class JourneyScreen extends StatefulWidget {
  const JourneyScreen({super.key, required this.code, this.linkKey});

  final String code;
  final String? linkKey;

  @override
  State<JourneyScreen> createState() => _JourneyScreenState();
}

class _JourneyScreenState extends State<JourneyScreen> {
  late final _api = context.read<FliqApi>();
  JourneyView? _view;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final v = await _api.journey(widget.code, key: widget.linkKey);
      if (mounted) setState(() => _view = v);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _open(int i) async {
    final v = _view!;
    await goThroughPortal(
      context,
      v.steps[i].portal.code,
      journey: v.code,
      linkKey: widget.linkKey,
      fromKind: 'journey',
      fromId: v.code,
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final v = _view;
    final next = v == null
        ? 0
        : v.done || v.progressStep == null
        ? 0
        : (v.progressStep! + 1).clamp(0, v.steps.length - 1);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Journey'),
        actions: [
          if (v != null)
            IconButton(
              tooltip: 'Share',
              icon: const Icon(Icons.ios_share_rounded),
              onPressed: () => SharePlus.instance.share(
                ShareParams(text: '${v.title} on FLIQ: ${v.url}'),
              ),
            ),
        ],
      ),
      body: _error != null
          ? EmptyState(
              icon: Icons.route_rounded,
              title: 'Journey not found',
              message: _error,
            )
          : v == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(FliqSizes.pad),
              children: [
                Text(
                  v.title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (v.description?.isNotEmpty ?? false)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      v.description!,
                      style: const TextStyle(color: FliqColors.muted),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 16),
                  child: Text(
                    [
                      if (v.owner != null) 'By @${v.owner!.username}',
                      '${v.steps.length} ${v.steps.length == 1 ? 'step' : 'steps'}',
                      if (v.done)
                        'You finished it'
                      else if (v.progressStep != null)
                        'You got to step ${v.progressStep! + 1}',
                    ].join(' · '),
                    key: const Key('journey_progress'),
                    style: const TextStyle(
                      color: FliqColors.muted2,
                      fontSize: 12,
                    ),
                  ),
                ),
                if (v.steps.isNotEmpty)
                  GradientButton(
                    key: const Key('journey_start'),
                    label: v.progressStep == null || v.done
                        ? 'Start'
                        : 'Carry on from step ${next + 1}',
                    icon: Icons.play_arrow_rounded,
                    onPressed: () => _open(next),
                  ),
                const SizedBox(height: 16),
                for (var i = 0; i < v.steps.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: PortalCard(
                      portal: v.steps[i].portal,
                      step: 'Step ${i + 1}',
                      onTap: v.steps[i].portal.canOpen ? () => _open(i) : null,
                    ),
                  ),
              ],
            ),
    );
  }
}
