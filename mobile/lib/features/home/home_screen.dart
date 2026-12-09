import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../feed/feed_screen.dart';
import '../live/live_list_screen.dart';
import '../profile/profile_screen.dart';

/// Signed-in shell: Home (the feed), LIVE and Profile tabs along the bottom.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;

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
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Home',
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
