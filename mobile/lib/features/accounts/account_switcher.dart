import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/saved_accounts.dart';
import '../../core/ui/fliq_theme.dart';
import '../feed/format.dart';

/// "Switch account" sheet: the signed-in account, the others saved on this
/// phone, and "Add account".
Future<void> showAccountSwitcher(BuildContext context) {
  final auth = context.read<AuthState>();
  final navigator = Navigator.of(context);
  return showModalBottomSheet<void>(
    context: context,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.all(14),
            child: Text(
              'Switch account',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
            ),
          ),
          if (auth.user != null)
            ListTile(
              leading: Avatar(
                url: auth.user!.avatarUrl,
                name: auth.user!.displayName,
                size: 40,
              ),
              title: Text(auth.user!.displayName),
              subtitle: Text('@${auth.user!.username}'),
              trailing: const Icon(Icons.check_circle, color: FliqColors.pink),
            ),
          for (final a in auth.otherAccounts)
            _AccountTile(
              account: a,
              onTap: () {
                Navigator.of(sheet).pop();
                navigator.popUntil((r) => r.isFirst);
                auth.switchTo(a);
              },
            ),
          if (auth.accounts.length < maxSavedAccounts)
            ListTile(
              key: const Key('add_account'),
              leading: const CircleAvatar(
                radius: 20,
                backgroundColor: Colors.white12,
                child: Icon(Icons.add, color: Colors.white),
              ),
              title: const Text('Add account'),
              onTap: () {
                Navigator.of(sheet).pop();
                navigator.popUntil((r) => r.isFirst);
                auth.addAccount();
              },
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

class _AccountTile extends StatelessWidget {
  const _AccountTile({required this.account, required this.onTap});
  final SavedAccount account;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    key: Key('account_${account.username}'),
    leading: Avatar(
      url: account.avatarUrl,
      name: account.displayName,
      size: 40,
    ),
    title: Text(account.displayName),
    subtitle: Text('@${account.username}'),
    onTap: onTap,
  );
}

/// On the sign-in screen: "Continue as" the accounts saved on this phone.
class SavedAccountsList extends StatelessWidget {
  const SavedAccountsList({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthState>();
    if (auth.accounts.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Continue as',
          style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        for (final a in auth.accounts)
          Card(
            color: Colors.white10,
            margin: const EdgeInsets.only(bottom: 8),
            child: _AccountTile(
              account: a,
              onTap: auth.isLoading ? () {} : () => auth.switchTo(a),
            ),
          ),
        const SizedBox(height: 8),
        const Text(
          'Or log in to another account',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white54, fontSize: 13),
        ),
        const SizedBox(height: 20),
      ],
    );
  }
}
