import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/auth/auth_repository.dart';
import 'core/auth/auth_state.dart';
import 'core/config/app_config.dart';
import 'core/data/fliq_api.dart';
import 'core/data/uploads_api.dart';
import 'core/networking/api_client.dart';
import 'core/push/push_messaging.dart';
import 'core/realtime/live_updates.dart';
import 'core/storage/token_storage.dart';
import 'features/auth/login_screen.dart';
import 'features/home/home_screen.dart';

void main() {
  runApp(
    FliqApp(
      tokenStorage: SecureTokenStorage(),
      push: FirebasePushMessaging.ifConfigured(),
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
  });

  final TokenStorage tokenStorage;

  /// Tests pass a client backed by a fake server.
  final ApiClient? apiClient;

  /// Tests pass a fake live-updates connection.
  final RealtimeConnector? realtimeConnector;

  /// Push notifications; null turns them off (tests). The real app uses
  /// Firebase when the build has its settings.
  final PushMessaging? push;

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
        Provider<FliqApi>(create: (_) => FliqApi(client)),
        Provider<UploadsApi>(create: (_) => UploadsApi(client)),
        Provider<AuthRepository>(
          create: (_) =>
              AuthRepository(apiClient: client, tokenStorage: tokenStorage),
        ),
        ChangeNotifierProvider<AuthState>(
          create: (c) =>
              AuthState(repository: c.read<AuthRepository>())..bootstrap(),
        ),
      ],
      child: MaterialApp(
        title: 'Fliq',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          brightness: Brightness.dark,
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFFFE2C55),
            brightness: Brightness.dark,
          ),
          scaffoldBackgroundColor: Colors.black,
        ),
        home: const AuthGate(),
      ),
    );
  }
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    final status = context.watch<AuthState>().status;
    return switch (status) {
      AuthStatus.unknown => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      AuthStatus.authenticated => const HomeScreen(),
      AuthStatus.unauthenticated => const LoginScreen(),
    };
  }
}
