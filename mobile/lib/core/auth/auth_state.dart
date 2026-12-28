import 'package:flutter/foundation.dart';

import '../networking/api_exception.dart';
import 'auth_repository.dart';
import 'fliq_user.dart';
import 'saved_accounts.dart';
import 'two_step.dart';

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

  /// Set after the right password when a 2-step code is needed too.
  TwoStepAsk? twoStep;

  /// Runs once just before signing out while still signed in (the home
  /// screen uses it to stop pushes to this phone).
  Future<void> Function()? beforeLogout;

  /// Other accounts signed in on this phone (switch without a password).
  List<SavedAccount> accounts = const [];

  /// Saved accounts other than the signed-in one.
  List<SavedAccount> get otherAccounts =>
      accounts.where((a) => a.userId != user?.id).toList();

  Future<void> bootstrap() async {
    user = await repository.fetchCurrentUser();
    status = user != null
        ? AuthStatus.authenticated
        : AuthStatus.unauthenticated;
    await _remember();
    notifyListeners();
  }

  Future<void> _remember() async {
    try {
      if (user != null) await repository.rememberCurrent(user!);
      accounts = await repository.savedAccounts();
    } catch (_) {
      // Switching accounts is a convenience; never block sign-in on it.
    }
  }

  Future<void> _leaveCurrent() async {
    final hook = beforeLogout;
    beforeLogout = null;
    if (hook != null) {
      try {
        await hook().timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    await _remember();
  }

  /// Signs in as another saved account. False (and [error]) if that
  /// account's session has ended; it is then removed from the list.
  Future<bool> switchTo(SavedAccount account) async {
    if (account.userId == user?.id) return true;
    if (status == AuthStatus.authenticated) await _leaveCurrent();
    status = AuthStatus.unknown;
    notifyListeners();
    await repository.useAccount(account);
    user = await repository.fetchCurrentUser();
    if (user == null) {
      await repository.logout();
      await repository.forget(account.userId);
      accounts = await repository.savedAccounts();
      error = 'That session ended. Sign in to @${account.username} again.';
      status = AuthStatus.unauthenticated;
      notifyListeners();
      return false;
    }
    error = null;
    status = AuthStatus.authenticated;
    await _remember();
    notifyListeners();
    return true;
  }

  /// Keeps this account saved and shows the sign-in screen for another.
  Future<void> addAccount() async {
    await _leaveCurrent();
    await repository.logout();
    user = null;
    status = AuthStatus.unauthenticated;
    notifyListeners();
  }

  Future<bool> login({required String identifier, required String password}) {
    return _runAuthAction(
      () => repository.login(identifier: identifier, password: password),
    );
  }

  Future<bool> finishTwoStep(TwoStepMethod method, String code) async {
    final ask = twoStep;
    if (ask == null) return false;
    final ok = await _runAuthAction(
      () => repository.finishTwoStep(ask, method, code),
    );
    if (ok) twoStep = null;
    return ok;
  }

  /// True once the email is on its way.
  Future<bool> emailTwoStepCode() async {
    final ask = twoStep;
    if (ask == null) return false;
    error = null;
    notifyListeners();
    try {
      await repository.emailTwoStepCode(ask);
      return true;
    } on ApiException catch (e) {
      error = e.message;
      notifyListeners();
      return false;
    }
  }

  void cancelTwoStep() {
    twoStep = null;
    error = null;
    notifyListeners();
  }

  void clearError() {
    error = null;
    notifyListeners();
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
      await _remember();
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
    final leaving = user?.id;
    await repository.logout();
    // Signing out removes this account from the switch list too.
    if (leaving != null) {
      try {
        await repository.forget(leaving);
        accounts = await repository.savedAccounts();
      } catch (_) {}
    }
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
      await _remember();
      return true;
    } on TwoStepRequired catch (e) {
      twoStep = e.ask;
      return false;
    } on ApiException catch (e) {
      error = e.message;
      // Took too long: back to the password, with the reason shown.
      if (e.statusCode == 410) twoStep = null;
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
