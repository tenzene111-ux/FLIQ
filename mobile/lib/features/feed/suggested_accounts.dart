import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/profile.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../profile/profile_screen.dart';
import 'format.dart';

/// "Suggested accounts" with Follow buttons, shown when the Following or
/// Friends feed is empty. [onFollowed] runs after each follow.
class SuggestedAccounts extends StatefulWidget {
  const SuggestedAccounts({super.key, this.onFollowed});
  final VoidCallback? onFollowed;

  @override
  State<SuggestedAccounts> createState() => _SuggestedAccountsState();
}

class _SuggestedAccountsState extends State<SuggestedAccounts> {
  List<SuggestedUser>? _users;
  final _followed = <String>{};

  @override
  void initState() {
    super.initState();
    context.read<FliqApi>().suggestedUsers().then(
      (u) => mounted ? setState(() => _users = u) : null,
      onError: (Object _) => mounted ? setState(() => _users = []) : null,
    );
  }

  Future<void> _follow(SuggestedUser s) async {
    final name = s.user.username;
    setState(() => _followed.add(name));
    try {
      await context.read<FliqApi>().setFollowing(name, true);
      widget.onFollowed?.call();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _followed.remove(name));
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final users = _users;
    if (users == null || users.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const Key('suggested_accounts'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 0, 4, 10),
          child: Text(
            'Suggested accounts',
            style: TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        SizedBox(
          height: 190,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: users.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (_, i) {
              final s = users[i];
              final done = _followed.contains(s.user.username);
              return GestureDetector(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ProfileScreen(username: s.user.username),
                  ),
                ),
                child: Container(
                  width: 130,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E1E24),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    children: [
                      Avatar(
                        url: s.user.avatarUrl,
                        name: s.user.displayName,
                        size: 56,
                        verified: s.user.isVerified,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        s.user.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '${formatCount(s.followerCount)} followers',
                        maxLines: 1,
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                        ),
                      ),
                      const Spacer(),
                      SizedBox(
                        width: double.infinity,
                        height: 32,
                        child: FilledButton(
                          key: Key('suggest_follow_${s.user.username}'),
                          style: FilledButton.styleFrom(
                            backgroundColor: done
                                ? Colors.white12
                                : FliqColors.pink,
                            padding: EdgeInsets.zero,
                          ),
                          onPressed: done ? null : () => _follow(s),
                          child: Text(done ? 'Following' : 'Follow'),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
