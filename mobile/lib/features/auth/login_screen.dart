import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../creator/creator_screen.dart' show openOnWebsite;
import '../accounts/account_switcher.dart';
import 'auth_backdrop.dart';
import 'register_screen.dart';
import 'social_buttons.dart';
import 'two_step_login_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _hidePassword = true;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit(AuthState auth) async {
    if (!_formKey.currentState!.validate()) return;
    await auth.login(
      identifier: _emailController.text.trim(),
      password: _passwordController.text,
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthState>();
    if (auth.twoStep != null) return const TwoStepLoginScreen();
    return Scaffold(
      body: AuthBackdrop(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Form(
                  key: _formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const AuthHeading(
                        title: 'Welcome back',
                        subtitle:
                            'Log in to continue watching, creating, sharing.',
                      ),
                      const SizedBox(height: 36),
                      const SavedAccountsList(),
                      if (auth.error != null) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: FliqColors.danger.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(
                              FliqSizes.radius,
                            ),
                            border: Border.all(
                              color: FliqColors.danger.withValues(alpha: 0.4),
                            ),
                          ),
                          child: Text(
                            auth.error!,
                            key: const Key('login_error'),
                            style: const TextStyle(color: FliqColors.danger),
                            textAlign: TextAlign.center,
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      LabeledField(
                        label: 'Email or username',
                        field: TextFormField(
                          key: const Key('login_email_field'),
                          controller: _emailController,
                          keyboardType: TextInputType.emailAddress,
                          autocorrect: false,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            hintText: 'you@example.com',
                          ),
                          validator: (value) =>
                              (value == null || value.trim().isEmpty)
                              ? 'Enter your email or username'
                              : null,
                        ),
                      ),
                      const SizedBox(height: 20),
                      LabeledField(
                        label: 'Password',
                        trailing: GestureDetector(
                          onTap: () =>
                              openOnWebsite(context, '/forgot-password'),
                          child: const Text(
                            'Forgot password?',
                            style: TextStyle(
                              color: FliqColors.cyan,
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        field: TextFormField(
                          key: const Key('login_password_field'),
                          controller: _passwordController,
                          obscureText: _hidePassword,
                          onFieldSubmitted: (_) => _submit(auth),
                          decoration: InputDecoration(
                            hintText: 'Your password',
                            suffixIcon: Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: IconButton(
                                tooltip: _hidePassword
                                    ? 'Show password'
                                    : 'Hide password',
                                color: FliqColors.muted,
                                icon: Icon(
                                  _hidePassword
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                ),
                                onPressed: () => setState(
                                  () => _hidePassword = !_hidePassword,
                                ),
                              ),
                            ),
                          ),
                          validator: (value) => (value == null || value.isEmpty)
                              ? 'Enter your password'
                              : null,
                        ),
                      ),
                      const SizedBox(height: 28),
                      GradientButton(
                        key: const Key('login_submit_button'),
                        label: 'Log in',
                        height: 54,
                        loading: auth.isLoading,
                        onPressed: () => _submit(auth),
                      ),
                      const SizedBox(height: 24),
                      const SocialSignIn(),
                      const SizedBox(height: 28),
                      Wrap(
                        alignment: WrapAlignment.center,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Text(
                            'New to Fliq? ',
                            style: TextStyle(
                              color: FliqColors.muted,
                              fontSize: 15,
                            ),
                          ),
                          GestureDetector(
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const RegisterScreen(),
                              ),
                            ),
                            child: const Text(
                              'Sign up',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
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
