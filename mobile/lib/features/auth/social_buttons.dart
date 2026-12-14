import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_repository.dart';
import '../../core/auth/auth_state.dart';
import '../../core/ui/fliq_theme.dart';

/// "or continue with" + Google / Apple buttons, like the website's sign-in
/// pages. They open the website's sign-in in a secure browser tab and come
/// back to the app signed in.
class SocialSignIn extends StatelessWidget {
  const SocialSignIn({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthState>();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Container(height: 1, color: FliqColors.border)),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                'or continue with',
                style: TextStyle(color: FliqColors.muted, fontSize: 12),
              ),
            ),
            Expanded(child: Container(height: 1, color: FliqColors.border)),
          ],
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: _ProviderButton(
                key: const Key('signin_google'),
                provider: SocialProvider.google,
                icon: const _GoogleMark(),
                enabled: !auth.isLoading,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _ProviderButton(
                key: const Key('signin_apple'),
                provider: SocialProvider.apple,
                icon: const Icon(Icons.apple, size: 20, color: Colors.white),
                enabled: !auth.isLoading,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ProviderButton extends StatelessWidget {
  const _ProviderButton({
    super.key,
    required this.provider,
    required this.icon,
    required this.enabled,
  });

  final SocialProvider provider;
  final Widget icon;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: OutlinedButton(
        onPressed: enabled
            ? () async {
                final auth = context.read<AuthState>();
                final ok = await auth.signInWith(provider);
                // Signed in from the sign-up page: close it so the home
                // screen underneath shows.
                if (ok && context.mounted) {
                  Navigator.of(context).popUntil((route) => route.isFirst);
                }
              }
            : null,
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          backgroundColor: FliqColors.surface,
          side: const BorderSide(color: FliqColors.border),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(FliqSizes.radius),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            icon,
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                provider.label,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A plain "G" in Google's colours (drawn, so no image file is needed).
class _GoogleMark extends StatelessWidget {
  const _GoogleMark();

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      shaderCallback: (rect) => const SweepGradient(
        colors: [
          Color(0xFFEA4335),
          Color(0xFFFBBC05),
          Color(0xFF34A853),
          Color(0xFF4285F4),
          Color(0xFFEA4335),
        ],
      ).createShader(rect),
      child: const Text(
        'G',
        style: TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.w800,
          height: 1,
        ),
      ),
    );
  }
}
