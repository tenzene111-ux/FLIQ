import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/auth/two_step.dart';
import '../../core/data/fliq_api.dart';
import '../../core/data/two_step_api.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';

String _name(TwoStepMethod m) =>
    m == TwoStepMethod.app ? 'Authenticator app' : 'Email';

/// Settings → Security → 2-step verification.
class TwoStepScreen extends StatefulWidget {
  const TwoStepScreen({super.key});

  @override
  State<TwoStepScreen> createState() => _TwoStepScreenState();
}

class _TwoStepScreenState extends State<TwoStepScreen> {
  late final FliqApi _api = context.read<FliqApi>();
  TwoStepStatus? _status;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final s = await _api.twoStepStatus();
      if (mounted) setState(() => _status = s);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  /// Asks for the password, then runs [step] with it.
  Future<void> _withPassword(Future<void> Function(String) step) async {
    final password = await showDialog<String>(
      context: context,
      builder: (_) => const _PasswordDialog(),
    );
    if (password == null || password.isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      await step(password);
    } on ApiException catch (e) {
      if (mounted) _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toggle(TwoStepMethod method, bool on) =>
      _withPassword((password) async {
        if (!on) {
          final s = await _api.disableTwoStep(method, password);
          if (mounted) setState(() => _status = s);
          return;
        }
        final setup = await _api.startTwoStep(method, password);
        if (!mounted) return;
        final done = await Navigator.of(context).push<_Enabled>(
          MaterialPageRoute(
            builder: (_) => _EnterCodeScreen(
              method: method,
              secret: setup.secret,
              link: setup.link,
              email: _status!.email,
            ),
          ),
        );
        if (done == null || !mounted) return;
        _say('${_name(method)} is on');
        await _load();
        if (done.backupCodes != null) await _showCodes(done.backupCodes!);
      });

  void _newCodes() => _withPassword((password) async {
    final codes = await _api.newBackupCodes(password);
    if (!mounted) return;
    await _load();
    await _showCodes(codes);
  });

  Future<void> _showCodes(List<String> codes) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (d) => AlertDialog(
        title: const Text('Save these backup codes'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              "Each one signs you in once if you lose your phone. You won't see them again.",
            ),
            const SizedBox(height: 16),
            Text(
              codes.join('\n'),
              key: const Key('backup_codes'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 17,
                height: 1.6,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () =>
                Clipboard.setData(ClipboardData(text: codes.join('\n'))),
            child: const Text('Copy'),
          ),
          TextButton(
            key: const Key('backup_codes_saved'),
            onPressed: () => Navigator.of(d).pop(),
            child: const Text("I've saved them"),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = _status;
    return Scaffold(
      appBar: AppBar(title: const Text('2-step verification')),
      body: s == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : TextButton(
                      onPressed: _load,
                      child: Text('$_error\nTap to try again'),
                    ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text(
                  "Asks for a code after your password, so a stolen password isn't enough to get in.",
                  style: TextStyle(color: FliqColors.muted),
                ),
                const SizedBox(height: 12),
                if (!s.hasPassword)
                  const Text(
                    'You sign in with Google or Apple, which have their own 2-step verification. Turn it on there.',
                  )
                else ...[
                  _row(
                    TwoStepMethod.app,
                    Icons.phonelink_lock_rounded,
                    'Google Authenticator, Authy and others',
                  ),
                  if (s.emailAvailable ||
                      s.methods.contains(TwoStepMethod.email))
                    _row(TwoStepMethod.email, Icons.mail_outline, s.email),
                ],
                if (s.on)
                  ListTile(
                    key: const Key('new_backup_codes'),
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.key_rounded),
                    title: const Text('Get new backup codes'),
                    subtitle: Text('${s.backupCodesLeft} left'),
                    enabled: !_busy,
                    onTap: _newCodes,
                  ),
              ],
            ),
    );
  }

  Widget _row(TwoStepMethod m, IconData icon, String subtitle) =>
      SwitchListTile(
        key: Key('two_step_${m.name}'),
        contentPadding: EdgeInsets.zero,
        secondary: Icon(icon),
        title: Text(_name(m)),
        subtitle: Text(subtitle),
        value: _status!.methods.contains(m),
        activeThumbColor: Colors.white,
        activeTrackColor: FliqColors.magenta,
        onChanged: _busy ? null : (on) => _toggle(m, on),
      );
}

class _Enabled {
  const _Enabled(this.backupCodes);
  final List<String>? backupCodes;
}

/// Shows the authenticator key (or says a code was emailed) and takes the
/// first code, which turns the method on.
class _EnterCodeScreen extends StatefulWidget {
  const _EnterCodeScreen({
    required this.method,
    required this.secret,
    required this.link,
    required this.email,
  });

  final TwoStepMethod method;
  final String? secret;
  final String? link;
  final String email;

  @override
  State<_EnterCodeScreen> createState() => _EnterCodeScreenState();
}

class _EnterCodeScreenState extends State<_EnterCodeScreen> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_code.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final codes = await context.read<FliqApi>().enableTwoStep(
        widget.method,
        _code.text.trim(),
      );
      if (mounted) Navigator.of(context).pop(_Enabled(codes));
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    }
  }

  Future<void> _openApp() async {
    var opened = false;
    try {
      opened = await launchUrl(
        Uri.parse(widget.link!),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      // No authenticator app on this phone.
    }
    if (!opened && mounted) {
      setState(
        () => _error = 'No authenticator app found. Install one, such as Google Authenticator, or copy the key.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.method == TwoStepMethod.app;
    return Scaffold(
      appBar: AppBar(title: Text(_name(widget.method))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            app
                ? 'Add FLIQ to your authenticator app, then enter the 6-digit code it shows.'
                : 'We sent a 6-digit code to ${widget.email}.',
          ),
          if (app) ...[
            const SizedBox(height: 16),
            OutlinedButton.icon(
              key: const Key('open_authenticator'),
              onPressed: _openApp,
              icon: const Icon(Icons.open_in_new_rounded),
              label: const Text('Open authenticator app'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                widget.secret ?? '',
                key: const Key('two_step_secret'),
                style: const TextStyle(fontFamily: 'monospace'),
              ),
              subtitle: const Text('Or type in this key'),
              trailing: IconButton(
                tooltip: 'Copy key',
                icon: const Icon(Icons.copy_rounded),
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: widget.secret ?? '')),
              ),
            ),
          ],
          const SizedBox(height: 16),
          TextField(
            key: const Key('two_step_first_code'),
            controller: _code,
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            decoration: InputDecoration(hintText: '123456', errorText: _error),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 16),
          GradientButton(
            key: const Key('two_step_turn_on'),
            label: 'Turn on',
            loading: _busy,
            onPressed: _submit,
          ),
        ],
      ),
    );
  }
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog();

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() => Navigator.of(context).pop(_text.text);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Enter your password'),
    content: TextField(
      key: const Key('two_step_password'),
      controller: _text,
      autofocus: true,
      obscureText: true,
      decoration: const InputDecoration(hintText: 'Password'),
      onSubmitted: (_) => _done(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      TextButton(
        key: const Key('two_step_continue'),
        onPressed: _done,
        child: const Text('Continue'),
      ),
    ],
  );
}
