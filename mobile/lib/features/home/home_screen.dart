import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../create/create_screen.dart';
import '../feed/feed_screen.dart';
import '../live/live_list_screen.dart';
import '../profile/profile_screen.dart';

/// Signed-in shell: Home (the feed), a "+" button to post, LIVE and Profile
/// along the bottom.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;

  Future<void> _openCreate() async {
    final status = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const CreateScreen(),
      ),
    );
    if (!mounted || status == null) return;
    final message = switch (status) {
      'published' => 'Posted to FLIQ!',
      'processing' => 'Still processing. Your post will appear on your profile in a few minutes.',
      _ => 'Saved.',
    };
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final username = context.select<AuthState, String?>(
      (a) => a.user?.username,
    );
    return Scaffold(
      backgroundColor: Colors.black,
      body: IndexedStack(
        index: _tab,
        sizing: StackFit.expand,
        children: [
          FeedScreen(isVisible: _tab == 0),
          LiveListScreen(isVisible: _tab == 1),
          if (username != null)
            ProfileScreen(
              key: ValueKey(username),
              username: username,
              showBack: false,
            )
          else
            const SizedBox(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        height: 60,
        backgroundColor: Colors.black,
        indicatorColor: Colors.transparent,
        // Destination 1 is the "+" button, not a tab.
        selectedIndex: _tab == 0 ? 0 : _tab + 1,
        onDestinationSelected: (i) {
          if (i == 1) {
            _openCreate();
          } else {
            setState(() => _tab = i == 0 ? 0 : i - 1);
          }
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Home',
          ),
          NavigationDestination(
            key: Key('create_button'),
            icon: Icon(Icons.add_box_outlined, size: 32),
            label: 'Post',
          ),
          NavigationDestination(
            key: Key('live_tab'),
            icon: Icon(Icons.live_tv_outlined),
            selectedIcon: Icon(Icons.live_tv),
            label: 'LIVE',
          ),
          NavigationDestination(
            key: Key('profile_tab'),
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: 'Profile',
          ),
        ],
      ),
    );
  }
}
