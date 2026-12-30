import '../live/fan_club.dart';
import '../realm/realm_list_screen.dart';
import '../agent/agent_setup_screen.dart';
import '../proof/proof_screen.dart';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../accounts/account_switcher.dart';

import '../../core/auth/auth_state.dart';
import '../../core/data/fliq_api.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/pip.dart';
import '../dna/dna_inbox_screen.dart';
import '../creator/creator_screen.dart' show CreatorScreen, openOnWebsite;
import '../profile/profile_screen.dart';
import '../voice/voice_settings_screen.dart';
import '../memory/memory_screen.dart';
import 'edit_profile_screen.dart';
import 'screen_time.dart';
import '../family/family_screen.dart';
import 'settings_pages.dart';
import '../portals/my_portals_screen.dart';
import '../dream/dreams_screen.dart';
import '../spot/spot_screen.dart';
import '../mirror/mirror_editor_screen.dart';
import '../opportunity/marketplace_screen.dart';
import '../../core/ui/coin.dart';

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
          'and coins. Time capsules you made are deleted too, even ones that '
          "haven't opened yet (the people they were for are told). It can't "
          'be undone.',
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

  void _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final username = context.watch<AuthState>().user?.username;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings and privacy')),
      body: ListView(
        key: const Key('settings_list'),
        children: [
          const _Group('Account'),
          _Row(
            key: const Key('settings_edit_profile'),
            icon: Icons.person_outline,
            label: 'Edit Profile',
            onTap: () => _push(const EditProfileScreen()),
          ),
          _Row(
            icon: Icons.shield_outlined,
            label: 'Account',
            onTap: () => _push(const AccountScreen()),
          ),
          _Row(
            key: const Key('settings_privacy'),
            icon: Icons.lock_outline,
            label: 'Privacy',
            onTap: () => _push(const PrivacySettingsScreen()),
          ),
          _Row(
            icon: Icons.verified_user_outlined,
            label: 'Security',
            onTap: () => _push(const SecurityScreen()),
          ),
          _Row(
            key: const Key('settings_notifications'),
            icon: Icons.notifications_none,
            label: 'Notifications',
            onTap: () => _push(const NotificationSettingsScreen()),
          ),
          _Row(
            coin: true,
            label: 'Coin Wallet',
            onTap: () => _push(const CreatorScreen()),
          ),
          const _Group('Content & Activity'),
          _Row(
            icon: Icons.tune,
            label: 'Content Preferences',
            onTap: () => _push(const ContentPreferencesScreen()),
          ),
          _Row(
            icon: Icons.comments_disabled_outlined,
            label: 'Comment Filters',
            onTap: () => _push(const CommentFiltersScreen()),
          ),
          ValueListenableBuilder<bool>(
            valueListenable: Pip.instance.enabled,
            builder: (_, on, _) => SwitchListTile(
              key: const Key('settings_pip'),
              secondary: const Icon(Icons.picture_in_picture_alt_rounded),
              title: const Text('Picture-in-picture'),
              subtitle: const Text('Keep watching in a small window'),
              value: on,
              activeThumbColor: Colors.black,
              activeTrackColor: FliqColors.magenta,
              onChanged: Pip.instance.setEnabled,
            ),
          ),
          _Row(
            icon: Icons.hourglass_bottom_rounded,
            label: 'Screen Time',
            onTap: () => _push(const ScreenTimeScreen()),
          ),
          _Row(
            key: const Key('settings_family'),
            icon: Icons.family_restroom_rounded,
            label: 'Family Pairing',
            onTap: () => _push(const FamilyScreen()),
          ),
          _Row(
            key: const Key('settings_agent'),
            icon: Icons.auto_awesome,
            label: 'Your AI (FLIQ AGENT)',
            onTap: () => _push(const AgentSetupScreen()),
          ),
          _Row(
            key: const Key('settings_portals'),
            icon: Icons.blur_circular_rounded,
            label: 'Portals & journeys',
            onTap: () => _push(const MyPortalsScreen()),
          ),
          _Row(
            key: const Key('settings_dream'),
            icon: Icons.auto_awesome,
            label: 'Dream (AI stories)',
            onTap: () => _push(const DreamsScreen()),
          ),
          _Row(
            key: const Key('settings_spot'),
            icon: Icons.place_outlined,
            label: 'Spot (places & location)',
            onTap: () => _push(const SpotScreen()),
          ),
          _Row(
            key: const Key('settings_mirror'),
            icon: Icons.view_in_ar_rounded,
            label: 'My 3D space (Mirror)',
            onTap: () => _push(const MirrorEditorScreen()),
          ),
          _Row(
            key: const Key('settings_realm'),
            icon: Icons.public_rounded,
            label: 'My worlds (Realm)',
            onTap: () => _push(const RealmListScreen(startOnMine: true)),
          ),
          if (username != null)
            _Row(
              key: const Key('settings_fan_clubs'),
              icon: Icons.favorite_outline,
              label: 'LIVE Fan Clubs',
              onTap: () => _push(MyFanClubsScreen(username: username)),
            ),
          _Row(
            key: const Key('settings_opportunity'),
            icon: Icons.handshake_outlined,
            label: 'Opportunities & deals',
            onTap: () => _push(const MarketplaceScreen()),
          ),
          _Row(
            key: const Key('settings_voice'),
            icon: Icons.translate_rounded,
            label: 'Translation (VOICE BRIDGE)',
            onTap: () => _push(const VoiceSettingsScreen()),
          ),
          _Row(
            key: const Key('settings_memory'),
            icon: Icons.manage_search,
            label: 'FLIQ Memory',
            onTap: () => _push(const MemoryScreen()),
          ),
          _Row(
            key: const Key('settings_proof'),
            icon: Icons.workspace_premium_outlined,
            label: 'Credentials (FLIQ PROOF)',
            onTap: () => _push(const ProofScreen()),
          ),
          _Row(
            key: const Key('settings_dna'),
            icon: Icons.account_tree_outlined,
            label: 'Credits, remixes & claims',
            onTap: () => _push(const DnaInboxScreen()),
          ),
          _Row(
            icon: Icons.person_off_outlined,
            label: 'Blocked Users',
            onTap: () => _push(const BlockedUsersScreen()),
          ),
          _Row(
            icon: Icons.language,
            label: 'Language',
            onTap: () => _push(const LanguageScreen()),
          ),
          if (username != null)
            _Row(
              icon: Icons.bookmark_border,
              label: 'Saved Videos',
              onTap: () =>
                  _push(ProfileScreen(username: username, initialTab: 'saved')),
            ),
          _Row(
            icon: Icons.download_outlined,
            label: 'Downloads',
            onTap: () => _push(const DownloadsScreen()),
          ),
          _Row(
            icon: Icons.history,
            label: 'Watch History',
            onTap: () => _push(const WatchHistoryScreen()),
          ),
          const _Group('Creator'),
          _Row(
            icon: Icons.build_outlined,
            label: 'Creator Tools',
            onTap: () => _push(const CreatorScreen()),
          ),
          _Row(
            icon: Icons.bar_chart,
            label: 'Analytics',
            onTap: () => _push(const CreatorScreen()),
          ),
          _Row(
            icon: Icons.account_balance_wallet_outlined,
            label: 'Monetization',
            onTap: () => openOnWebsite(context, '/settings/monetization'),
          ),
          _Row(
            icon: Icons.payments_outlined,
            label: 'Payouts',
            onTap: () => openOnWebsite(context, '/settings/payouts'),
          ),
          // Paid promotion stays on the website: app stores only allow
          // in-app purchases of digital services through their own billing.
          const _Group('Support'),
          _Row(
            icon: Icons.help_outline,
            label: 'Help Center',
            onTap: () => _push(const HelpScreen()),
          ),
          _Row(
            icon: Icons.flag_outlined,
            label: 'Report a Problem',
            onTap: () => _push(const ReportProblemScreen()),
          ),
          _Row(
            icon: Icons.description_outlined,
            label: 'Terms of Service',
            onTap: () => openOnWebsite(context, '/terms'),
          ),
          _Row(
            icon: Icons.privacy_tip_outlined,
            label: 'Privacy Policy',
            onTap: () => openOnWebsite(context, '/privacy'),
          ),
          const Divider(height: 32),
          ListTile(
            key: const Key('settings_switch_account'),
            leading: const Icon(Icons.switch_account_outlined),
            title: const Text('Switch account'),
            onTap: () => showAccountSwitcher(context),
          ),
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
            key: const Key('deactivate_account'),
            leading: const Icon(
              Icons.pause_circle_outline,
              color: FliqColors.danger,
            ),
            title: const Text(
              'Deactivate account',
              style: TextStyle(color: FliqColors.danger),
            ),
            onTap: () => _push(const DeactivateScreen()),
          ),
          ListTile(
            key: const Key('delete_account'),
            leading: const Icon(Icons.delete_forever, color: FliqColors.danger),
            title: const Text(
              'Delete account',
              style: TextStyle(color: FliqColors.danger),
            ),
            enabled: !_busy,
            onTap: _deleteAccount,
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
    child: Text(
      title.toUpperCase(),
      style: const TextStyle(
        color: FliqColors.muted2,
        fontSize: 12,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.6,
      ),
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    this.icon,
    this.coin = false,
    required this.label,
    required this.onTap,
  });

  final IconData? icon;
  final bool coin;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: coin ? const CoinIcon(size: 24) : Icon(icon, color: Colors.white),
    title: Text(label, style: const TextStyle(fontSize: 15)),
    trailing: const Icon(Icons.chevron_right, color: FliqColors.muted2),
    onTap: onTap,
  );
}
