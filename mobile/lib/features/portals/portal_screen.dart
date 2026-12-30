import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/portals_api.dart';
import '../../core/models/portal.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../profile/profile_screen.dart';
import 'portal_card.dart';
import 'portal_nav.dart';

/// A portal opened from a link: shows where it leads before going through,
/// or why it can't open (and the creator's profile instead, when that helps).
class PortalScreen extends StatefulWidget {
  const PortalScreen({
    super.key,
    required this.code,
    this.linkKey,
    this.journey,
  });

  final String code;
  final String? linkKey;
  final String? journey;

  @override
  State<PortalScreen> createState() => _PortalScreenState();
}

class _PortalScreenState extends State<PortalScreen> {
  late final _api = context.read<FliqApi>();
  PortalView? _view;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final v = await _api.portal(
        widget.code,
        key: widget.linkKey,
        journey: widget.journey,
      );
      if (mounted) setState(() => _view = v);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _go() async {
    setState(() => _busy = true);
    await goThroughPortal(
      context,
      widget.code,
      linkKey: widget.linkKey,
      journey: widget.journey,
      fromKind: 'link',
      fromId: widget.code,
    );
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _follow(String username) async {
    setState(() => _busy = true);
    try {
      await _api.setFollowing(username, true);
      await _load();
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final v = _view;
    return Scaffold(
      appBar: AppBar(title: const Text('Portal')),
      body: _error != null
          ? EmptyState(
              icon: Icons.blur_off_rounded,
              title: 'Portal not found',
              message: _error,
            )
          : v == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(FliqSizes.pad),
              children: [
                if (v.journey != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      'Step ${v.journey!.step + 1} of ${v.journey!.total} · ${v.journey!.title}',
                      style: const TextStyle(color: FliqColors.muted),
                    ),
                  ),
                PortalCard(portal: v.portal),
                if (v.portal.owner != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      'A portal by @${v.portal.owner!.username}',
                      style: const TextStyle(
                        color: FliqColors.muted2,
                        fontSize: 12,
                      ),
                    ),
                  ),
                const SizedBox(height: 20),
                if (v.portal.canOpen)
                  GradientButton(
                    key: const Key('portal_go'),
                    label: v.portal.action == 'join'
                        ? 'Join and open'
                        : v.portal.action == 'wait'
                        ? 'Not started yet'
                        : 'Go through',
                    icon: Icons.blur_circular_rounded,
                    loading: _busy,
                    onPressed: v.portal.action == 'wait' ? null : _go,
                  )
                else if (v.portal.need == 'follow' && v.portal.owner != null)
                  GradientButton(
                    key: const Key('portal_follow'),
                    label: 'Follow @${v.portal.owner!.username}',
                    loading: _busy,
                    onPressed: () => _follow(v.portal.owner!.username),
                  )
                else if (v.portal.fallbackUsername != null)
                  OutlinedButton(
                    key: const Key('portal_fallback'),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            ProfileScreen(username: v.portal.fallbackUsername!),
                      ),
                    ),
                    child: Text(
                      'See ${v.portal.fallbackTitle ?? 'their profile'}',
                    ),
                  ),
              ],
            ),
    );
  }
}
