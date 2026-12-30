import 'features/settings/screen_time.dart';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/auth/auth_repository.dart';
import 'core/auth/auth_state.dart';
import 'core/config/app_config.dart';
import 'core/crash/crash_reports.dart';
import 'core/data/fliq_api.dart';
import 'core/data/uploads_api.dart';
import 'core/links/deep_links.dart';
import 'core/models/family.dart';
import 'core/networking/api_client.dart';
import 'core/push/push_messaging.dart';
import 'core/realtime/live_updates.dart';
import 'core/storage/token_storage.dart';
import 'core/ui/fliq_theme.dart';
import 'core/ui/fliq_widgets.dart';
import 'core/ui/pip.dart';
import 'features/create/post_queue.dart';
import 'features/auth/login_screen.dart';
import 'features/family/family_guard.dart';
import 'features/family/family_lock_screen.dart';
import 'features/home/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await startCrashReports();
  runApp(
    FliqApp(
      tokenStorage: SecureTokenStorage(),
      push: FirebasePushMessaging.ifConfigured(),
      deepLinks: AppDeepLinks(),
    ),
  );
}

class FliqApp extends StatelessWidget {
  const FliqApp({
    super.key,
    required this.tokenStorage,
    this.apiClient,
    this.realtimeConnector,
    this.push,
    this.deepLinks,
  });

  final TokenStorage tokenStorage;

  /// Tests pass a client backed by a fake server.
  final ApiClient? apiClient;

  /// Tests pass a fake live-updates connection.
  final RealtimeConnector? realtimeConnector;

  /// Push notifications; null turns them off (tests). The real app uses
  /// Firebase when the build has its settings.
  final PushMessaging? push;

  /// fliqapp.app links that open the app; null in tests.
  final DeepLinks? deepLinks;

  @override
  Widget build(BuildContext context) {
    final client =
        apiClient ??
        ApiClient(baseUrl: AppConfig.apiBaseUrl, tokenStorage: tokenStorage);
    return MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: client),
        Provider<RealtimeConnector?>.value(value: realtimeConnector),
        Provider<PushMessaging?>.value(value: push),
        Provider<DeepLinks?>.value(value: deepLinks),
        Provider<FliqApi>(create: (_) => FliqApi(client)),
        Provider<UploadsApi>(create: (_) => UploadsApi(client)),
        Provider<AuthRepository>(
          create: (_) =>
              AuthRepository(apiClient: client, tokenStorage: tokenStorage),
        ),
        // Background posting: outlives the screens it was started from.
        ChangeNotifierProvider<PostQueue>(create: (_) => PostQueue()),
        ChangeNotifierProvider<ScreenTime>(
          create: (_) => ScreenTime()..start(),
        ),
        ChangeNotifierProvider<FamilyGuard>(
          create: (c) => FamilyGuard(c.read<FliqApi>()),
        ),
        ChangeNotifierProvider<AuthState>(
          create: (c) =>
              AuthState(repository: c.read<AuthRepository>())..bootstrap(),
        ),
      ],
      child: MaterialApp(
        title: 'FLIQ',
        debugShowCheckedModeBanner: false,
        theme: FliqTheme.dark(),
        builder: (_, child) => PipLayer(child: child!),
        home: const AuthGate(),
      ),
    );
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final AuthState _auth = context.read<AuthState>();
  late final FamilyGuard _family = context.read<FamilyGuard>();
  FamilyLock? _lock;

  @override
  void initState() {
    super.initState();
    _family
      ..onWarning = _warn
      ..addListener(_onFamily);
    _auth.addListener(_onAuth);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onAuth());
  }

  @override
  void dispose() {
    _family
      ..onWarning = null
      ..removeListener(_onFamily);
    _auth.removeListener(_onAuth);
    super.dispose();
  }

  void _onAuth() {
    if (_auth.status == AuthStatus.unknown) return;
    _family.watch(
      _auth.status == AuthStatus.authenticated ? _auth.user?.id : null,
    );
  }

  /// A teen's time is up: close whatever is open on top of the lock screen.
  void _onFamily() {
    if (!mounted || _family.lock == _lock) return;
    setState(() => _lock = _family.lock);
    if (_lock != null) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  void _warn() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('FLIQ closes for you in 5 minutes')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthState>();
    return switch (auth.status) {
      AuthStatus.unknown => const Scaffold(body: Center(child: FliqLogo())),
      AuthStatus.authenticated when _lock != null => FamilyLockScreen(
        lock: _lock!,
      ),
      // A fresh home per account, so switching accounts starts clean.
      AuthStatus.authenticated => HomeScreen(key: ValueKey(auth.user?.id)),
      AuthStatus.unauthenticated => const LoginScreen(),
    };
  }
}
