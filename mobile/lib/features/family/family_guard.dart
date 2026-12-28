import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/data/family_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/family.dart';
import '../../core/networking/api_exception.dart';

/// Holds a paired teen to the time limits their parent set, and tells the
/// server how long FLIQ was used. Does nothing for everyone else. The rules
/// are kept on the phone too, so going offline doesn't lift them.
class FamilyGuard extends ChangeNotifier with WidgetsBindingObserver {
  FamilyGuard(
    this._api, {
    DateTime Function()? clock,
    this.tick = const Duration(seconds: 30),
  }) : _clock = clock ?? DateTime.now {
    WidgetsBinding.instance.addObserver(this);
  }

  final FliqApi _api;
  final DateTime Function() _clock;
  final Duration tick;

  /// A warning this long before FLIQ closes.
  static const warning = Duration(minutes: 5);

  /// The server refuses more in one go.
  static const _maxReport = 3600;

  String? _userId;
  FamilyParent? _parent;
  FamilyLock? _lock;
  bool _soon = false;
  bool _foreground = true;
  bool _sending = false;
  Timer? _timer;

  /// Seconds not reported yet, by day.
  Map<String, int> _pending = {};

  /// The parent looking after this account, if any.
  FamilyParent? get parent => _parent;

  /// Why FLIQ is closed for the teen right now, or null.
  FamilyLock? get lock => _lock;

  /// Shown shortly before FLIQ closes.
  VoidCallback? onWarning;

  String get _key => 'family_$_userId';

  /// Follows whoever is signed in (null when nobody is).
  Future<void> watch(String? userId) async {
    if (userId == _userId) return;
    _userId = userId;
    _parent = null;
    _pending = {};
    _soon = false;
    _timer?.cancel();
    _timer = null;
    _check();
    if (userId == null) return;
    await _load(userId);
    if (_userId == userId) await refresh();
  }

  Future<void> _load(String userId) async {
    try {
      final saved = (await SharedPreferences.getInstance()).getString(_key);
      if (saved == null || _userId != userId) return;
      final j = jsonDecode(saved) as Map<String, dynamic>;
      _parent = FamilyParent.fromJson(j['parent']);
      _pending = (j['pending'] as Map).cast<String, int>();
      _check();
    } catch (e) {
      debugPrint('[family] $e');
    }
  }

  Future<void> _save() async {
    final key = _key, parent = _parent, pending = {..._pending};
    try {
      final p = await SharedPreferences.getInstance();
      if (parent == null) {
        await p.remove(key);
      } else {
        await p.setString(
          key,
          jsonEncode({'parent': parent.toJson(), 'pending': pending}),
        );
      }
    } catch (e) {
      debugPrint('[family] $e');
    }
  }

  /// Asks the server for the rules, after reporting any time not sent yet.
  Future<void> refresh() async {
    final userId = _userId;
    if (userId == null || _sending) return;
    _sending = true;
    try {
      FamilyOverview? latest;
      for (final day in _pending.keys.toList()) {
        final seconds = _pending[day]!.clamp(0, _maxReport);
        try {
          if (seconds > 0) latest = await _api.reportScreenTime(day, seconds);
        } on ApiException catch (e) {
          // No longer paired, or too long ago to count: drop it.
          if (e.statusCode != 404 && e.statusCode != 422) rethrow;
        }
        if (_userId != userId) return;
        final left = (_pending[day] ?? 0) - seconds;
        left > 0 ? _pending[day] = left : _pending.remove(day);
      }
      latest ??= await _api.family();
      if (_userId == userId) use(latest);
    } catch (_) {
      // Offline: the rules on the phone still count.
    } finally {
      _sending = false;
      // Someone else signed in meanwhile.
      if (_userId != null && _userId != userId) unawaited(refresh());
    }
  }

  /// Takes in fresh rules from the server.
  void use(FamilyOverview overview) {
    _parent = overview.parent;
    if (_parent == null) _pending = {};
    _check();
    notifyListeners();
    _save();
  }

  int get usedToday {
    final today = dayKey(_clock());
    return (_parent?.secondsOn(today) ?? 0) + (_pending[today] ?? 0);
  }

  void _check() {
    final rules = _parent?.rules;
    final now = _clock();
    final lock = rules?.lockAt(now, usedToday);
    final soon =
        lock == null &&
        rules?.lockAt(now.add(warning), usedToday + warning.inSeconds) != null;
    if (soon && !_soon) onWarning?.call();
    _soon = soon;
    if (_parent == null) {
      _timer?.cancel();
      _timer = null;
    } else {
      _timer ??= Timer.periodic(tick, (_) => count(tick.inSeconds));
    }
    if (lock == _lock) return;
    _lock = lock;
    notifyListeners();
  }

  /// Counts [seconds] of use (the timer calls this; tests call it directly).
  Future<void> count(int seconds) async {
    if (_parent == null || !_foreground) return;
    if (_lock == null) {
      final today = dayKey(_clock());
      _pending[today] = (_pending[today] ?? 0) + seconds;
    }
    _check();
    await _save();
    await refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground && _userId != null) {
      _check();
      refresh();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
