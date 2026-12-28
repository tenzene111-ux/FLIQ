import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/auth/fliq_user.dart';
import '../../core/data/family_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/format.dart';
import '../profile/qr_screen.dart';
import 'family_guard.dart';

const _qrPrefix = 'fliq-family:';

/// The code in a parent's QR picture, or null when it's some other QR.
String? familyCodeFromQr(String raw) =>
    raw.startsWith(_qrPrefix) ? raw.substring(_qrPrefix.length) : null;

/// The parent shows this to their teen, and it closes once they're paired.
class FamilyCodeScreen extends StatefulWidget {
  const FamilyCodeScreen({super.key});

  @override
  State<FamilyCodeScreen> createState() => _FamilyCodeScreenState();
}

class _FamilyCodeScreenState extends State<FamilyCodeScreen> {
  late final FliqApi _api = context.read<FliqApi>();
  Timer? _poll;
  Set<String>? _before;
  String? _code;
  String? _error;

  @override
  void initState() {
    super.initState();
    _newCode();
    _poll = Timer.periodic(const Duration(seconds: 4), (_) => _check());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<Set<String>> _teens() async => {
    for (final t in (await _api.family()).teens) t.user.username,
  };

  Future<void> _newCode() async {
    setState(() {
      _code = null;
      _error = null;
    });
    try {
      _before ??= await _teens();
      final code = await _api.familyCode();
      if (mounted) setState(() => _code = code);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _check() async {
    final before = _before;
    if (before == null || _code == null) return;
    try {
      final added = (await _teens()).difference(before);
      if (added.isEmpty || !mounted) return;
      _poll?.cancel();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Paired with @${added.first}')),
      );
      Navigator.of(context).pop();
    } catch (_) {
      // The next check catches up.
    }
  }

  @override
  Widget build(BuildContext context) {
    final code = _code;
    return Scaffold(
      appBar: AppBar(title: const Text("Pair with your teen")),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Text(
            "On your teen's phone, open FLIQ, then Settings, Family Pairing, I'm the teen. Then scan this code or type it in.",
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          if (_error != null)
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: FliqColors.danger),
            )
          else if (code == null)
            const Center(child: CircularProgressIndicator())
          else ...[
            Center(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: QrImageView(
                  data: '$_qrPrefix$code',
                  size: 220,
                  backgroundColor: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              '${code.substring(0, 4)} ${code.substring(4)}',
              key: const Key('family_code'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w700,
                letterSpacing: 3,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Works once, for 10 minutes.',
              textAlign: TextAlign.center,
              style: TextStyle(color: FliqColors.muted),
            ),
          ],
          const SizedBox(height: 16),
          TextButton(onPressed: _newCode, child: const Text('New code')),
        ],
      ),
    );
  }
}

/// The teen enters the parent's code, sees who it is and what it means, and
/// agrees.
class FamilyJoinScreen extends StatefulWidget {
  const FamilyJoinScreen({super.key});

  @override
  State<FamilyJoinScreen> createState() => _FamilyJoinScreenState();
}

class _FamilyJoinScreenState extends State<FamilyJoinScreen> {
  final _code = TextEditingController();
  FliqUser? _parent;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function(FliqApi api) step) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await step(context.read<FliqApi>());
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _parent = null;
          _error = e.message;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _look() async {
    if (_code.text.trim().isEmpty) return;
    await _run((api) async {
      final parent = await api.familyCodeOwner(_code.text.trim());
      if (mounted) setState(() => _parent = parent);
    });
  }

  Future<void> _scan() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => const ScanQrScreen(
          title: "Scan your parent's code",
          pick: familyCodeFromQr,
        ),
      ),
    );
    if (code == null || !mounted) return;
    _code.text = code;
    await _look();
  }

  Future<void> _agree() => _run((api) async {
    final family = await api.joinFamily(_code.text.trim());
    if (!mounted) return;
    context.read<FamilyGuard?>()?.use(family);
    Navigator.of(context).pop();
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Pair with your parent')),
    body: ListView(
      padding: const EdgeInsets.all(24),
      children: _parent == null ? _enter() : _confirm(_parent!),
    ),
  );

  List<Widget> _enter() => [
    const Text(
      "Ask your parent to open FLIQ, then Settings, Family Pairing, I'm the parent.",
      textAlign: TextAlign.center,
    ),
    const SizedBox(height: 24),
    GradientButton(
      key: const Key('family_scan'),
      label: 'Scan their code',
      icon: Icons.qr_code_scanner,
      onPressed: _scan,
    ),
    const SizedBox(height: 24),
    TextField(
      key: const Key('family_code_field'),
      controller: _code,
      textCapitalization: TextCapitalization.characters,
      autocorrect: false,
      decoration: InputDecoration(
        hintText: 'Or type the code',
        errorText: _error,
      ),
      onSubmitted: (_) => _look(),
    ),
    const SizedBox(height: 12),
    OutlinedButton(
      key: const Key('family_code_next'),
      onPressed: _busy ? null : _look,
      child: const Text('Next'),
    ),
  ];

  List<Widget> _confirm(FliqUser p) {
    Widget line(IconData icon, String text) => ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(text, style: const TextStyle(fontSize: 14)),
    );
    return [
      Center(
        child: Avatar(url: p.avatarUrl, name: p.displayName, size: 80),
      ),
      const SizedBox(height: 12),
      Text(
        'Is ${p.displayName} your parent?',
        key: const Key('family_confirm'),
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
      ),
      Text(
        '@${p.username}',
        textAlign: TextAlign.center,
        style: const TextStyle(color: FliqColors.muted),
      ),
      const SizedBox(height: 16),
      line(
        Icons.visibility_outlined,
        'They see how long you use FLIQ each day.',
      ),
      line(
        Icons.tune,
        'They set your screen time, time away, search, who can message you, private account and blocked words.',
      ),
      line(
        Icons.lock_outline,
        "They can't read your messages or see what you search for.",
      ),
      line(
        Icons.logout,
        'You can leave any time. They are told, and their settings stop 48 hours later.',
      ),
      const SizedBox(height: 16),
      GradientButton(
        key: const Key('family_agree'),
        label: 'Agree and pair',
        loading: _busy,
        onPressed: _agree,
      ),
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Not now'),
      ),
    ];
  }
}
