import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../../core/data/fliq_api.dart';
import '../../core/networking/api_exception.dart';
import '../creator/creator_screen.dart' show openOnWebsite;

/// Settings: legal pages, sign out and account deletion (app stores require
/// that people can delete their account from inside the app).
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _busy = false;

  Future<void> _deleteAccount() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete your account?'),
        content: const Text(
          'This permanently deletes your profile, videos, comments, messages '
          'and coins. It can\'t be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('confirm_delete_account'),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Delete forever'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() => _busy = true);
    final api = context.read<FliqApi>();
    final auth = context.read<AuthState>();
    final navigator = Navigator.of(context);
    try {
      await api.deleteAccount();
      navigator.popUntil((r) => r.isFirst);
      await auth.logout();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.privacy_tip_outlined),
            title: const Text('Privacy Policy'),
            onTap: () => openOnWebsite(context, '/privacy'),
          ),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: const Text('Terms of Service'),
            onTap: () => openOnWebsite(context, '/terms'),
          ),
          ListTile(
            leading: const Icon(Icons.flag_outlined),
            title: const Text('Report a problem'),
            onTap: () => openOnWebsite(context, '/settings/report-problem'),
          ),
          const Divider(),
          ListTile(
            key: const Key('settings_sign_out'),
            leading: const Icon(Icons.logout),
            title: const Text('Sign out'),
            onTap: () {
              Navigator.of(context).popUntil((r) => r.isFirst);
              context.read<AuthState>().logout();
            },
          ),
          ListTile(
            key: const Key('delete_account'),
            leading: const Icon(Icons.delete_forever, color: Colors.red),
            title: const Text(
              'Delete account',
              style: TextStyle(color: Colors.red),
            ),
            enabled: !_busy,
            onTap: _deleteAccount,
          ),
        ],
      ),
    );
  }
}
