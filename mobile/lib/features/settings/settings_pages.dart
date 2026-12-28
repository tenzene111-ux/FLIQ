import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/fliq_user.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/video.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/format.dart';
import '../feed/video_grid.dart';
import '../feed/video_pager_screen.dart';
import 'two_step_screen.dart';

void _snack(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

/// Shared by the pages whose switches are saved in /api/settings.
abstract class _SettingsPageState<T extends StatefulWidget> extends State<T> {
  Map<String, dynamic>? settings;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final s = await context.read<FliqApi>().settings();
      if (mounted) setState(() => settings = s);
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  /// Changes a setting at once and saves it; puts it back if saving fails.
  Future<void> update(Map<String, dynamic> patch) async {
    final before = Map<String, dynamic>.from(settings ?? {});
    setState(() => settings = {...?settings, ...patch});
    try {
      await context.read<FliqApi>().updateSettings(patch);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => settings = before);
      _snack(context, e.message);
    }
  }

  bool flag(String key) => settings?[key] == true;

  Widget toggle(String key, String label, {String? description}) =>
      SwitchListTile(
        key: Key('setting_$key'),
        title: Text(label),
        subtitle: description == null
            ? null
            : Text(
                description,
                style: const TextStyle(color: FliqColors.muted2, fontSize: 12),
              ),
        value: flag(key),
        activeTrackColor: FliqColors.magenta,
        onChanged: (v) => update({key: v}),
      );

  Widget page(String title, List<Widget> Function() children) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: error != null
        ? EmptyState(
            icon: Icons.cloud_off_outlined,
            title: "Couldn't load your settings",
            message: error,
            actionLabel: 'Try again',
            onAction: () {
              setState(() => error = null);
              load();
            },
          )
        : settings == null
        ? const SkeletonList(rows: 6)
        : ListView(children: children()),
  );
}

class PrivacySettingsScreen extends StatefulWidget {
  const PrivacySettingsScreen({super.key});
  @override
  State<PrivacySettingsScreen> createState() => _PrivacyState();
}

class _PrivacyState extends _SettingsPageState<PrivacySettingsScreen> {
  @override
  Widget build(BuildContext context) => page('Privacy', () {
    final who = (settings?['allowMessagesFrom'] as String?) ?? 'everyone';
    return [
      toggle(
        'privateAccount',
        'Private account',
        description: 'Only approved followers can see your videos',
      ),
      toggle('allowComments', 'Allow comments on my videos'),
      toggle('allowDuet', 'Allow duet & repost'),
      toggle('allowStitch', 'Allow stitch'),
      toggle('allowDownloads', 'Allow video downloads'),
      toggle(
        'showActivityStatus',
        'Show activity status',
        description: "Let others see when you're online",
      ),
      toggle(
        'readReceipts',
        'Read receipts',
        description: "Let people see when you've read their messages (mutual: you won't see theirs either if this is off)",
      ),
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Text('Who can message you'),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: SegmentedButton<String>(
          key: const Key('setting_allowMessagesFrom'),
          segments: const [
            ButtonSegment(value: 'everyone', label: Text('Everyone')),
            ButtonSegment(value: 'followers', label: Text('Followers')),
            ButtonSegment(value: 'none', label: Text('No one')),
          ],
          selected: {who},
          onSelectionChanged: (s) => update({'allowMessagesFrom': s.first}),
        ),
      ),
      const SizedBox(height: 24),
    ];
  });
}

class NotificationSettingsScreen extends StatefulWidget {
  const NotificationSettingsScreen({super.key});
  @override
  State<NotificationSettingsScreen> createState() => _NotificationsState();
}

class _NotificationsState
    extends _SettingsPageState<NotificationSettingsScreen> {
  @override
  Widget build(BuildContext context) => page(
    'Notifications',
    () => [
      const _Header('Push notifications'),
      toggle('pushLikes', 'Likes'),
      toggle('pushComments', 'Comments'),
      toggle('pushFollowers', 'New followers'),
      toggle('pushMentions', 'Mentions'),
      toggle('pushMessages', 'Messages'),
      const _Header('Email'),
      toggle('emailNotifications', 'Email notifications'),
    ],
  );
}

const _languages = [
  ('en', 'English'),
  ('es', 'Español'),
  ('fr', 'Français'),
  ('de', 'Deutsch'),
  ('pt', 'Português'),
  ('ja', '日本語'),
  ('ko', '한국어'),
  ('ar', 'العربية'),
  ('hi', 'हिन्दी'),
];

class LanguageScreen extends StatefulWidget {
  const LanguageScreen({super.key});
  @override
  State<LanguageScreen> createState() => _LanguageState();
}

class _LanguageState extends _SettingsPageState<LanguageScreen> {
  @override
  Widget build(BuildContext context) => page('Language', () {
    final current = (settings?['language'] as String?) ?? 'en';
    return [
      for (final (code, label) in _languages)
        ListTile(
          key: Key('language_$code'),
          title: Text(label),
          trailing: code == current
              ? const Icon(Icons.check, color: FliqColors.magenta)
              : null,
          onTap: () => update({'language': code}),
        ),
    ];
  });
}

const _categories = [
  ('music', 'Music'),
  ('dance', 'Dance'),
  ('comedy', 'Comedy'),
  ('gaming', 'Gaming'),
  ('sports', 'Sports'),
  ('travel', 'Travel'),
  ('food', 'Food'),
  ('fashion', 'Fashion'),
  ('technology', 'Technology'),
  ('education', 'Education'),
  ('fitness', 'Fitness'),
  ('art', 'Art'),
  ('lifestyle', 'Lifestyle'),
];

class ContentPreferencesScreen extends StatefulWidget {
  const ContentPreferencesScreen({super.key});
  @override
  State<ContentPreferencesScreen> createState() => _ContentState();
}

class _ContentState extends _SettingsPageState<ContentPreferencesScreen> {
  final _keyword = TextEditingController();
  Set<String>? _interests;
  bool _saving = false;

  @override
  Future<void> load() async {
    await super.load();
    try {
      final me = await context.read<FliqApi>().me();
      final raw = me['interests'];
      final list = raw is String ? jsonDecode(raw) : raw;
      if (mounted) {
        setState(
          () => _interests = {
            for (final i in (list is List ? list : const [])) '$i',
          },
        );
      }
    } catch (_) {
      if (mounted) setState(() => _interests = {});
    }
  }

  @override
  void dispose() {
    _keyword.dispose();
    super.dispose();
  }

  List<String> get _keywords {
    final raw = settings?['keywordFilters'];
    try {
      final list = raw is String ? jsonDecode(raw) : raw;
      return [for (final k in (list is List ? list : const [])) '$k'];
    } catch (_) {
      return [];
    }
  }

  Future<void> _setKeywords(List<String> next) =>
      update({'keywordFilters': next});

  Future<void> _saveInterests() async {
    setState(() => _saving = true);
    final api = context.read<FliqApi>();
    try {
      await api.updateMe({'interests': _interests!.toList()});
      await api.refreshFeed().catchError((Object _) {});
      if (mounted) _snack(context, 'Preferences updated');
    } on ApiException catch (e) {
      if (mounted) _snack(context, e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => page('Content Preferences', () {
    final keywords = _keywords;
    return [
      const _Header('Filter keywords'),
      const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16),
        child: Text(
          "Videos with these words or hashtags won't show in your feeds.",
          style: TextStyle(color: FliqColors.muted2, fontSize: 12),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
        child: TextField(
          key: const Key('keyword_input'),
          controller: _keyword,
          maxLength: 60,
          decoration: InputDecoration(
            hintText: 'Add a word or #hashtag',
            suffixIcon: IconButton(
              key: const Key('keyword_add'),
              icon: const Icon(Icons.add),
              onPressed: () {
                final k = _keyword.text.trim().replaceFirst(RegExp('^#'), '');
                _keyword.clear();
                if (k.isEmpty || keywords.contains(k)) return;
                _setKeywords([...keywords, k]);
              },
            ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final k in keywords)
              InputChip(
                label: Text(k),
                onDeleted: () =>
                    _setKeywords(keywords.where((x) => x != k).toList()),
              ),
          ],
        ),
      ),
      const _Header('Your interests'),
      if (_interests == null)
        const Padding(
          padding: EdgeInsets.all(16),
          child: Center(child: CircularProgressIndicator()),
        )
      else ...[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (slug, label) in _categories)
                FilterChip(
                  key: Key('interest_$slug'),
                  label: Text(label),
                  selected: _interests!.contains(slug),
                  selectedColor: FliqColors.magenta.withValues(alpha: 0.3),
                  onSelected: (on) => setState(
                    () => on ? _interests!.add(slug) : _interests!.remove(slug),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: GradientButton(
            key: const Key('save_interests'),
            label: 'Save interests',
            loading: _saving,
            onPressed: _saveInterests,
          ),
        ),
      ],
      const _Header('Motion'),
      toggle('reducedMotion', 'Reduce motion'),
      const SizedBox(height: 24),
    ];
  });
}

class SecurityScreen extends StatefulWidget {
  const SecurityScreen({super.key});
  @override
  State<SecurityScreen> createState() => _SecurityState();
}

class _SecurityState extends State<SecurityScreen> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_next.text.length < 8) {
      _snack(context, 'Use at least 8 characters for the new password');
      return;
    }
    if (_next.text != _confirm.text) {
      _snack(context, "New passwords don't match");
      return;
    }
    setState(() => _busy = true);
    try {
      await context.read<FliqApi>().changePassword(_current.text, _next.text);
      if (!mounted) return;
      _snack(context, 'Password updated');
      Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (mounted) _snack(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Security')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Change password',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('current_password'),
            controller: _current,
            obscureText: true,
            decoration: const InputDecoration(hintText: 'Current password'),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('new_password'),
            controller: _next,
            obscureText: true,
            decoration: const InputDecoration(hintText: 'New password'),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('confirm_password'),
            controller: _confirm,
            obscureText: true,
            decoration: const InputDecoration(hintText: 'Confirm new password'),
          ),
          const SizedBox(height: 18),
          GradientButton(
            key: const Key('change_password'),
            label: 'Update password',
            loading: _busy,
            onPressed: _submit,
          ),
          const SizedBox(height: 28),
          ListTile(
            key: const Key('two_step_row'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.verified_user_outlined),
            title: const Text('2-step verification'),
            subtitle: const Text('Ask for a code after your password'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const TwoStepScreen()),
            ),
          ),
        ],
      ),
    );
  }
}

class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key});
  @override
  State<AccountScreen> createState() => _AccountState();
}

class _AccountState extends State<AccountScreen> {
  Map<String, dynamic>? _me;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    context
        .read<FliqApi>()
        .me()
        .then((m) {
          if (mounted) setState(() => _me = m);
        })
        .catchError((Object _) {
          if (mounted) setState(() => _me = {});
        });
  }

  Future<void> _verify() async {
    setState(() => _sending = true);
    try {
      await context.read<FliqApi>().sendVerificationEmail();
      if (mounted) _snack(context, 'Check your email for a link.');
    } on ApiException catch (e) {
      if (mounted) _snack(context, e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = _me;
    final verified = me?['emailVerified'] == true;
    return Scaffold(
      appBar: AppBar(title: const Text('Account')),
      body: me == null
          ? const SkeletonList(rows: 3)
          : ListView(
              children: [
                ListTile(
                  title: const Text('Username'),
                  subtitle: Text('@${me['username'] ?? ''}'),
                ),
                ListTile(
                  title: const Text('Email'),
                  subtitle: Text('${me['email'] ?? ''}'),
                  trailing: verified
                      ? const Chip(
                          avatar: Icon(
                            Icons.verified,
                            size: 16,
                            color: FliqColors.success,
                          ),
                          label: Text('Verified'),
                        )
                      : TextButton(
                          key: const Key('send_verification'),
                          onPressed: _sending ? null : _verify,
                          child: const Text('Verify'),
                        ),
                ),
              ],
            ),
    );
  }
}

class BlockedUsersScreen extends StatefulWidget {
  const BlockedUsersScreen({super.key});
  @override
  State<BlockedUsersScreen> createState() => _BlockedState();
}

class _BlockedState extends State<BlockedUsersScreen> {
  List<FliqUser>? _users;

  @override
  void initState() {
    super.initState();
    context
        .read<FliqApi>()
        .blockedUsers()
        .then((u) {
          if (mounted) setState(() => _users = u);
        })
        .catchError((Object _) {
          if (mounted) setState(() => _users = []);
        });
  }

  Future<void> _unblock(FliqUser u) async {
    try {
      await context.read<FliqApi>().unblock(u.username);
      if (!mounted) return;
      setState(() => _users!.remove(u));
      _snack(context, 'Unblocked @${u.username}');
    } on ApiException catch (e) {
      if (mounted) _snack(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final users = _users;
    return Scaffold(
      appBar: AppBar(title: const Text('Blocked Users')),
      body: users == null
          ? const SkeletonList()
          : users.isEmpty
          ? const EmptyState(
              icon: Icons.person_off_outlined,
              title: "You haven't blocked anyone",
            )
          : ListView(
              children: [
                for (final u in users)
                  ListTile(
                    leading: Avatar(url: u.avatarUrl, name: u.displayName),
                    title: Text(u.displayName),
                    subtitle: Text('@${u.username}'),
                    trailing: OutlinedButton(
                      key: Key('unblock_${u.username}'),
                      onPressed: () => _unblock(u),
                      child: const Text('Unblock'),
                    ),
                  ),
              ],
            ),
    );
  }
}

class WatchHistoryScreen extends StatefulWidget {
  const WatchHistoryScreen({super.key});
  @override
  State<WatchHistoryScreen> createState() => _HistoryState();
}

class _HistoryState extends State<WatchHistoryScreen> {
  late final Future<List<FliqVideo>> _videos = context
      .read<FliqApi>()
      .watchHistory();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Watch History')),
      body: FutureBuilder<List<FliqVideo>>(
        future: _videos,
        builder: (context, snap) {
          if (snap.hasError) {
            return const EmptyState(
              icon: Icons.cloud_off_outlined,
              title: "Couldn't load your history",
            );
          }
          final videos = snap.data;
          if (videos == null) return const SkeletonList();
          if (videos.isEmpty) {
            return const EmptyState(
              icon: Icons.history,
              title: 'No watch history yet',
              message: 'Videos you watch will show up here.',
            );
          }
          return CustomScrollView(
            slivers: [
              SliverVideoGrid(
                videos: videos,
                onOpen: (i) => openVideoPager(context, videos, i),
              ),
            ],
          );
        },
      ),
    );
  }
}

class DownloadsScreen extends StatelessWidget {
  const DownloadsScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Downloads')),
    body: const EmptyState(
      icon: Icons.download_outlined,
      title: 'Downloads',
      message: "Videos you download for offline viewing will be listed here. With each video's 'Allow downloads' switch you control whether viewers can save your posts.",
    ),
  );
}

const _faq = [
  (
    'How do I post a video?',
    'Tap the + button in the navigation bar, record or upload a clip, edit it, then tap Post.',
  ),
  (
    'How do I make my account private?',
    'Go to Settings → Privacy and turn on Private account. Only approved followers will see your videos.',
  ),
  (
    'How do I recover my password?',
    "On the sign-in screen, tap 'Forgot password?' and follow the instructions sent to your email.",
  ),
  (
    "Why can't I see videos from someone I follow?",
    "They may have set that video's visibility to Followers only or Only me, or removed it.",
  ),
  (
    'How do I report a video or user?',
    'Tap the ⋯ menu on a video or profile and choose Report, then select a reason.',
  ),
  (
    'How do I delete my account?',
    'Go to Settings → Delete account. This permanently removes your videos, messages and data.',
  ),
  (
    'Can I download videos?',
    "If the creator has allowed downloads, you'll see a download option in the share sheet.",
  ),
  (
    'How does the For You feed work?',
    'It ranks videos using your interests, watch history, and how people engage with each video.',
  ),
];

class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Help Center')),
    body: ListView(
      children: [
        for (final (q, a) in _faq)
          ExpansionTile(
            title: Text(q, style: const TextStyle(fontWeight: FontWeight.w600)),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            expandedAlignment: Alignment.centerLeft,
            children: [
              Text(a, style: const TextStyle(color: FliqColors.muted)),
            ],
          ),
      ],
    ),
  );
}

class ReportProblemScreen extends StatefulWidget {
  const ReportProblemScreen({super.key});
  @override
  State<ReportProblemScreen> createState() => _ReportState();
}

class _ReportState extends State<ReportProblemScreen> {
  final _details = TextEditingController();
  bool _busy = false;
  bool _done = false;

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_details.text.trim().length < 5) return;
    setState(() => _busy = true);
    try {
      await context.read<FliqApi>().reportProblem(_details.text.trim());
      if (mounted) setState(() => _done = true);
    } on ApiException catch (e) {
      if (mounted) _snack(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Report a Problem')),
    body: _done
        ? const EmptyState(
            icon: Icons.check_circle_outline,
            title: 'Thanks for telling us',
            message: "We'll look into it.",
          )
        : ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                "Tell us what went wrong. Include what you were doing and what you expected to happen.",
                style: TextStyle(color: FliqColors.muted),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('problem_details'),
                controller: _details,
                maxLines: 6,
                minLines: 4,
                maxLength: 2000,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              GradientButton(
                key: const Key('send_problem'),
                label: 'Send',
                loading: _busy,
                onPressed: _details.text.trim().length < 5 ? null : _send,
              ),
            ],
          ),
  );
}

class DeactivateScreen extends StatefulWidget {
  const DeactivateScreen({super.key});
  @override
  State<DeactivateScreen> createState() => _DeactivateState();
}

class _DeactivateState extends State<DeactivateScreen> {
  bool _busy = false;

  Future<void> _deactivate() async {
    setState(() => _busy = true);
    final api = context.read<FliqApi>();
    final auth = context.read<AuthState>();
    final navigator = Navigator.of(context);
    try {
      await api.deactivate();
      navigator.popUntil((r) => r.isFirst);
      await auth.logout();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _snack(context, e.message);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Deactivate account')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Deactivating hides your profile, videos and comments until you sign in again. Nothing is deleted.',
          style: TextStyle(color: FliqColors.muted),
        ),
        const SizedBox(height: 20),
        FilledButton(
          key: const Key('confirm_deactivate'),
          style: FilledButton.styleFrom(
            backgroundColor: FliqColors.danger,
            minimumSize: const Size.fromHeight(48),
          ),
          onPressed: _busy ? null : _deactivate,
          child: const Text('Deactivate my account'),
        ),
      ],
    ),
  );
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
    child: Text(
      text.toUpperCase(),
      style: const TextStyle(
        color: FliqColors.muted2,
        fontSize: 12,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.6,
      ),
    ),
  );
}

/// Comments on your videos with these words are hidden from everyone but the
/// person who wrote them (like TikTok's "Filter keywords" for comments).
class CommentFiltersScreen extends StatefulWidget {
  const CommentFiltersScreen({super.key});
  @override
  State<CommentFiltersScreen> createState() => _CommentFiltersState();
}

class _CommentFiltersState extends _SettingsPageState<CommentFiltersScreen> {
  final _word = TextEditingController();

  @override
  void dispose() {
    _word.dispose();
    super.dispose();
  }

  List<String> get _words {
    final raw = settings?['commentFilters'];
    try {
      final list = raw is String ? jsonDecode(raw) : raw;
      return [for (final k in (list is List ? list : const [])) '$k'];
    } catch (_) {
      return [];
    }
  }

  @override
  Widget build(BuildContext context) => page('Comment Filters', () {
    final words = _words;
    return [
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Text(
          'Comments on your videos that contain these words are hidden. '
          'The person who wrote one still sees it, so they won\'t know.',
          style: TextStyle(color: FliqColors.muted2, fontSize: 13),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
        child: TextField(
          key: const Key('comment_filter_input'),
          controller: _word,
          maxLength: 60,
          decoration: InputDecoration(
            hintText: 'Add a word',
            suffixIcon: IconButton(
              key: const Key('comment_filter_add'),
              icon: const Icon(Icons.add),
              onPressed: () {
                final w = _word.text.trim();
                _word.clear();
                if (w.isEmpty || words.contains(w) || words.length >= 50) {
                  return;
                }
                update({
                  'commentFilters': [...words, w],
                });
              },
            ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final w in words)
              InputChip(
                label: Text(w),
                onDeleted: () => update({
                  'commentFilters': words.where((x) => x != w).toList(),
                }),
              ),
          ],
        ),
      ),
    ];
  });
}
