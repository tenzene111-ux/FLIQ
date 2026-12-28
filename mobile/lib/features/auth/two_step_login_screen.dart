import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/two_step.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import 'auth_backdrop.dart';

/// After the password: the 2-step verification code.
class TwoStepLoginScreen extends StatefulWidget {
  const TwoStepLoginScreen({super.key});

  @override
  State<TwoStepLoginScreen> createState() => _TwoStepLoginScreenState();
}

class _TwoStepLoginScreenState extends State<TwoStepLoginScreen> {
  late final TwoStepAsk _ask = context.read<AuthState>().twoStep!;
  late TwoStepMethod _method = _ask.methods.firstOrNull ?? TwoStepMethod.backup;
  final _code = TextEditingController();
  bool _sent = false;
  bool _sending = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  bool get _mustSend => _method == TwoStepMethod.email && !_sent;

  Future<void> _sendEmail() async {
    setState(() => _sending = true);
    final ok = await context.read<AuthState>().emailTwoStepCode();
    if (mounted) {
      setState(() {
        _sending = false;
        _sent = _sent || ok;
      });
    }
  }

  void _submit() {
    if (_mustSend) {
      _sendEmail();
    } else if (_code.text.trim().isNotEmpty) {
      context.read<AuthState>().finishTwoStep(_method, _code.text.trim());
    }
  }

  void _choose(TwoStepMethod method) {
    context.read<AuthState>().clearError();
    setState(() => _method = method);
    _code.clear();
    if (_mustSend) _sendEmail();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthState>();
    final hint = switch (_method) {
      TwoStepMethod.app =>
        'Enter the 6-digit code from your authenticator app.',
      TwoStepMethod.email =>
        _sent
            ? 'We sent a 6-digit code to ${_ask.email}.'
            : "We'll send a 6-digit code to ${_ask.email}.",
      TwoStepMethod.backup =>
        'Enter one of the backup codes you saved. Each one works once.',
    };
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) auth.cancelTwoStep();
      },
      child: Scaffold(
        body: AuthBackdrop(
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AuthHeading(title: '2-step verification', subtitle: hint),
                      const SizedBox(height: 32),
                      if (auth.error != null) ...[
                        Text(
                          auth.error!,
                          key: const Key('two_step_error'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: FliqColors.danger),
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (!_mustSend) ...[
                        TextField(
                          key: const Key('two_step_code'),
                          controller: _code,
                          autofocus: true,
                          autocorrect: false,
                          autofillHints: const [AutofillHints.oneTimeCode],
                          keyboardType: _method == TwoStepMethod.backup
                              ? TextInputType.text
                              : TextInputType.number,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 22,
                            letterSpacing: 4,
                          ),
                          decoration: InputDecoration(
                            hintText: _method == TwoStepMethod.backup
                                ? 'abcd-efgh'
                                : '123456',
                          ),
                          onSubmitted: (_) => _submit(),
                        ),
                        const SizedBox(height: 20),
                      ],
                      GradientButton(
                        key: const Key('two_step_submit'),
                        label: _mustSend ? 'Send code' : 'Log in',
                        height: 54,
                        loading: auth.isLoading || _sending,
                        onPressed: _submit,
                      ),
                      const SizedBox(height: 16),
                      if (_method == TwoStepMethod.email && _sent)
                        TextButton(
                          onPressed: _sending ? null : _sendEmail,
                          child: const Text('Send a new code'),
                        ),
                      for (final m in [..._ask.methods, TwoStepMethod.backup])
                        if (m != _method)
                          TextButton(
                            key: Key('two_step_use_${m.name}'),
                            onPressed: () => _choose(m),
                            child: Text(switch (m) {
                              TwoStepMethod.app => 'Use my authenticator app',
                              TwoStepMethod.email => 'Email me a code',
                              TwoStepMethod.backup => 'Use a backup code',
                            }),
                          ),
                      TextButton(
                        key: const Key('two_step_back'),
                        onPressed: auth.cancelTwoStep,
                        child: const Text(
                          'Back',
                          style: TextStyle(color: FliqColors.muted),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
