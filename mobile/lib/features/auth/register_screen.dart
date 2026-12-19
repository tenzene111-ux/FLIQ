import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import 'auth_backdrop.dart';
import 'social_buttons.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _hidePassword = true;

  @override
  void dispose() {
    _emailController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit(AuthState auth) async {
    if (!_formKey.currentState!.validate()) return;
    final ok = await auth.register(
      email: _emailController.text.trim(),
      password: _passwordController.text,
      username: _usernameController.text.trim(),
      // Like the website, the display name starts as the username.
      displayName: _usernameController.text.trim(),
    );
    if (ok && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthState>();
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(backgroundColor: Colors.transparent),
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
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const AuthHeading(
                        title: 'Create your account',
                        subtitle: 'Join Fliq and start sharing your world.',
                      ),
                      const SizedBox(height: 32),
                      if (auth.error != null) ...[
                        Text(
                          auth.error!,
                          key: const Key('register_error'),
                          style: const TextStyle(color: FliqColors.danger),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                      ],
                      LabeledField(
                        label: 'Email',
                        field: TextFormField(
                          key: const Key('register_email_field'),
                          controller: _emailController,
                          keyboardType: TextInputType.emailAddress,
                          autocorrect: false,
                          decoration: const InputDecoration(
                            hintText: 'you@example.com',
                          ),
                          validator: (value) =>
                              (value == null || !value.contains('@'))
                              ? 'Enter a valid email'
                              : null,
                        ),
                      ),
                      const SizedBox(height: 18),
                      LabeledField(
                        label: 'Username',
                        field: TextFormField(
                          key: const Key('register_username_field'),
                          controller: _usernameController,
                          autocorrect: false,
                          decoration: const InputDecoration(
                            hintText: 'yourname',
                          ),
                          validator: (value) =>
                              (value == null || value.trim().length < 3)
                              ? 'Username must be at least 3 characters'
                              : null,
                        ),
                      ),
                      const SizedBox(height: 18),
                      LabeledField(
                        label: 'Password',
                        field: TextFormField(
                          key: const Key('register_password_field'),
                          controller: _passwordController,
                          obscureText: _hidePassword,
                          onFieldSubmitted: (_) => _submit(auth),
                          decoration: InputDecoration(
                            hintText: 'At least 8 characters',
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
                          validator: (value) =>
                              (value == null || value.length < 8)
                              ? 'Password must be at least 8 characters'
                              : null,
                        ),
                      ),
                      const SizedBox(height: 28),
                      GradientButton(
                        key: const Key('register_submit_button'),
                        label: 'Sign up',
                        height: 54,
                        loading: auth.isLoading,
                        onPressed: () => _submit(auth),
                      ),
                      const SizedBox(height: 24),
                      const SocialSignIn(),
                      const SizedBox(height: 24),
                      Wrap(
                        alignment: WrapAlignment.center,
                        children: [
                          const Text(
                            'Already have an account? ',
                            style: TextStyle(
                              color: FliqColors.muted,
                              fontSize: 15,
                            ),
                          ),
                          GestureDetector(
                            onTap: () => Navigator.of(context).pop(),
                            child: const Text(
                              'Log in',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'By signing up you agree to the Fliq Terms and Privacy Policy.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: FliqColors.muted2,
                          fontSize: 12,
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
