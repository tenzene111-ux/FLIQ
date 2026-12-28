import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../../core/data/family_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/family.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import 'family_format.dart';
import 'family_guard.dart';
import 'family_screen.dart';

/// Instead of the app while a teen's time is up.
class FamilyLockScreen extends StatefulWidget {
  const FamilyLockScreen({super.key, required this.lock});
  final FamilyLock lock;

  @override
  State<FamilyLockScreen> createState() => _FamilyLockScreenState();
}

class _FamilyLockScreenState extends State<FamilyLockScreen> {
  bool _busy = false;
  String? _note;

  Future<void> _ask() async {
    setState(() => _busy = true);
    String note;
    try {
      await context.read<FliqApi>().askForMoreTime();
      note = 'Asked. FLIQ opens by itself if your parent says yes.';
    } on ApiException catch (e) {
      note = e.message;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _note = note;
    });
  }

  @override
  Widget build(BuildContext context) {
    final parent = context.watch<FamilyGuard>().parent;
    final away = widget.lock == FamilyLock.timeAway;
    final until = parent?.rules.awayTo;
    return Scaffold(
      key: const Key('family_lock'),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: Column(
              children: [
                Icon(
                  away ? Icons.bedtime_rounded : Icons.hourglass_bottom_rounded,
                  size: 64,
                  color: FliqColors.magenta,
                ),
                const SizedBox(height: 20),
                Text(
                  away ? 'Time away from FLIQ' : "That's your time for today",
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  away && until != null
                      ? 'FLIQ opens again at ${clockTime(context, until)}.'
                      : 'You used your ${minutesText(parent?.rules.dailyMinutes ?? 0)} of FLIQ. Come back tomorrow.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: FliqColors.muted),
                ),
                const SizedBox(height: 32),
                GradientButton(
                  key: const Key('family_ask'),
                  label: 'Ask for more time',
                  loading: _busy,
                  onPressed: _ask,
                ),
                if (_note != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(_note!, textAlign: TextAlign.center),
                  ),
                const SizedBox(height: 16),
                TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const FamilyScreen(),
                    ),
                  ),
                  child: const Text('Family Pairing'),
                ),
                TextButton(
                  key: const Key('family_lock_logout'),
                  onPressed: context.read<AuthState>().logout,
                  child: const Text('Log out'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
