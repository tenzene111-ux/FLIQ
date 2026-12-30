import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/portals_api.dart';
import '../../core/models/portal.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import 'portal_card.dart';
import 'portal_nav.dart';

/// The portals you went through (last 90 days, only you can see it).
class PortalHistoryScreen extends StatefulWidget {
  const PortalHistoryScreen({super.key});

  @override
  State<PortalHistoryScreen> createState() => _PortalHistoryScreenState();
}

class _PortalHistoryScreenState extends State<PortalHistoryScreen> {
  late final _api = context.read<FliqApi>();
  List<PortalVisitItem>? _items;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final items = await _api.portalHistory();
      if (mounted) setState(() => _items = items);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _clear() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Clear your portal history?'),
        content: const Text('This only clears your own history.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('history_clear_yes'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    await _api.clearPortalHistory();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Where I went'),
        actions: [
          if (items?.isNotEmpty ?? false)
            IconButton(
              key: const Key('history_clear'),
              tooltip: 'Clear history',
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: _clear,
            ),
        ],
      ),
      body: _error != null
          ? EmptyState(icon: Icons.history_rounded, title: _error!)
          : items == null
          ? const Center(child: CircularProgressIndicator())
          : items.isEmpty
          ? const EmptyState(
              icon: Icons.history_rounded,
              title: 'No portals yet',
              message: 'Portals you go through show here for 90 days. Only you can see this.',
            )
          : ListView.separated(
              padding: const EdgeInsets.all(FliqSizes.pad),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (_, i) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4, left: 4),
                    child: Text(
                      portalWhen(items[i].at),
                      style: const TextStyle(
                        color: FliqColors.muted2,
                        fontSize: 11,
                      ),
                    ),
                  ),
                  PortalCard(
                    portal: items[i].portal,
                    onTap: items[i].portal.canOpen
                        ? () => goThroughPortal(
                            context,
                            items[i].portal.code,
                            fromKind: 'history',
                            fromId: items[i].portal.code,
                          )
                        : null,
                  ),
                ],
              ),
            ),
    );
  }
}
