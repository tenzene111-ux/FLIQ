import 'package:flutter/foundation.dart';

import '../networking/api_exception.dart';
import 'auth_repository.dart';
import 'fliq_user.dart';

enum AuthStatus { unknown, authenticated, unauthenticated }

/// App-wide auth state, exposed via Provider. `unknown` is the splash state
/// while bootstrap() checks for a stored session against the real backend.
class AuthState extends ChangeNotifier {
  AuthState({required this.repository}) {
    // A session the server rejects (expired, account suspended) signs out.
    repository.apiClient.onUnauthorized = () {
      if (status == AuthStatus.authenticated) logout();
    };
  }

  final AuthRepository repository;

  AuthStatus status = AuthStatus.unknown;
  FliqUser? user;
  String? error;
  bool isLoading = false;

  /// Runs once just before signing out while still signed in (the home
  /// screen uses it to stop pushes to this phone).
  Future<void> Function()? beforeLogout;

  Future<void> bootstrap() async {
    user = await repository.fetchCurrentUser();
    status = user != null
        ? AuthStatus.authenticated
        : AuthStatus.unauthenticated;
    notifyListeners();
  }

  Future<bool> login({required String identifier, required String password}) {
    return _runAuthAction(
      () => repository.login(identifier: identifier, password: password),
    );
  }

  Future<bool> register({
    required String email,
    required String password,
    required String username,
    required String displayName,
  }) {
    return _runAuthAction(
      () => repository.register(
        email: email,
        password: password,
        username: username,
        displayName: displayName,
      ),
    );
  }

  /// Google or Apple sign-in (also signs up a new person).
  Future<bool> signInWith(SocialProvider provider) async {
    isLoading = true;
    error = null;
    notifyListeners();
    try {
      final signedIn = await repository.signInWithProvider(provider);
      if (signedIn == null) return false; // closed the sign-in page
      user = signedIn;
      status = AuthStatus.authenticated;
      return true;
    } on ApiException catch (e) {
      error = e.message;
      return false;
    } catch (_) {
      error = '${provider.label} sign-in didn\'t finish. Please try again.';
      return false;
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  /// After the profile is edited, so every screen shows the new details.
  void setUser(FliqUser updated) {
    user = updated;
    notifyListeners();
  }

  Future<void> logout() async {
    final hook = beforeLogout;
    beforeLogout = null;
    if (hook != null) {
      try {
        await hook().timeout(const Duration(seconds: 5));
      } catch (_) {
        // Signing out must work offline too.
      }
    }
    await repository.logout();
    user = null;
    status = AuthStatus.unauthenticated;
    notifyListeners();
  }

  Future<bool> _runAuthAction(Future<FliqUser> Function() action) async {
    isLoading = true;
    error = null;
    notifyListeners();
    try {
      user = await action();
      status = AuthStatus.authenticated;
      return true;
    } on ApiException catch (e) {
      error = e.message;
      return false;
    } catch (_) {
      error = 'Something went wrong. Check your connection and try again.';
      return false;
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }
}
