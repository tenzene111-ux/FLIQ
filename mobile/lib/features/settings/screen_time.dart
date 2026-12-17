import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Daily screen time limit and break reminders, kept on this phone (like
/// TikTok's Screen time). Counts time while the app is open and in front.
class ScreenTime extends ChangeNotifier with WidgetsBindingObserver {
  ScreenTime({
    DateTime Function()? clock,
    this.tick = const Duration(seconds: 30),
  }) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final Duration tick;

  static const limitOptions = [0, 30, 60, 90, 120, 180];
  static const breakOptions = [0, 10, 20, 30, 60];

  /// Minutes a day before a reminder (0 = off).
  int dailyLimit = 0;

  /// Minutes in one go before suggesting a break (0 = off).
  int breakEvery = 0;

  /// Seconds used today.
  int usedToday = 0;
  int _session = 0;
  String _day = '';
  String _limitShownOn = '';

  /// Shown when a reminder is due (the home screen shows a dialog).
  void Function(ScreenTimeAlert alert)? onAlert;

  Timer? _timer;
  bool _foreground = true;

  String get _today {
    final d = _clock();
    return '${d.year}-${d.month}-${d.day}';
  }

  Future<void> start() async {
    try {
      await _load();
    } catch (e) {
      debugPrint('[screen time] $e');
    }
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(tick, (_) => addSeconds(tick.inSeconds));
    notifyListeners();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    dailyLimit = p.getInt('st_limit') ?? 0;
    breakEvery = p.getInt('st_break') ?? 0;
    _day = p.getString('st_day') ?? _today;
    usedToday = _day == _today ? (p.getInt('st_used') ?? 0) : 0;
    _limitShownOn = p.getString('st_shown') ?? '';
    _day = _today;
  }

  Future<void> _save(Future<void> Function(SharedPreferences p) write) async {
    try {
      await write(await SharedPreferences.getInstance());
    } catch (e) {
      debugPrint('[screen time] $e');
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    // Coming back after a while starts a new session for break reminders.
    if (!_foreground) _session = 0;
  }

  /// Counts [seconds] of use (the timer calls this; tests call it directly).
  Future<void> addSeconds(int seconds) async {
    if (!_foreground) return;
    if (_today != _day) {
      _day = _today;
      usedToday = 0;
    }
    usedToday += seconds;
    _session += seconds;
    if (breakEvery > 0 && _session >= breakEvery * 60) {
      _session = 0;
      onAlert?.call(ScreenTimeAlert.takeBreak);
    }
    if (dailyLimit > 0 &&
        usedToday >= dailyLimit * 60 &&
        _limitShownOn != _day) {
      _limitShownOn = _day;
      onAlert?.call(ScreenTimeAlert.dailyLimit);
    }
    notifyListeners();
    await _save((p) async {
      await p.setString('st_day', _day);
      await p.setInt('st_used', usedToday);
      await p.setString('st_shown', _limitShownOn);
    });
  }

  Future<void> setDailyLimit(int minutes) async {
    dailyLimit = minutes;
    _limitShownOn = '';
    notifyListeners();
    await _save((p) async {
      await p.setInt('st_limit', minutes);
      await p.setString('st_shown', '');
    });
  }

  Future<void> setBreakEvery(int minutes) async {
    breakEvery = minutes;
    _session = 0;
    notifyListeners();
    await _save((p) => p.setInt('st_break', minutes));
  }
}

enum ScreenTimeAlert { dailyLimit, takeBreak }

/// The reminder dialog. Closing it keeps watching (no lock-out).
Future<void> showScreenTimeAlert(BuildContext context, ScreenTimeAlert alert) =>
    showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        key: Key('screen_time_${alert.name}'),
        icon: Icon(
          alert == ScreenTimeAlert.dailyLimit
              ? Icons.hourglass_bottom_rounded
              : Icons.self_improvement_rounded,
          size: 40,
        ),
        title: Text(
          alert == ScreenTimeAlert.dailyLimit
              ? "You've reached your daily limit"
              : 'Time for a break?',
        ),
        content: Text(
          alert == ScreenTimeAlert.dailyLimit
              ? 'You set a screen time limit for today. You can keep watching '
                    'or change the limit in Settings.'
              : "You've been scrolling for a while. Stretch, drink some "
                    'water, and come back later.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(d).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );

String _minutes(int m) => m == 0
    ? 'Off'
    : m < 60
    ? '$m minutes'
    : m % 60 == 0
    ? '${m ~/ 60} ${m == 60 ? 'hour' : 'hours'}'
    : '${m ~/ 60} h ${m % 60} min';

/// Settings → Screen time.
class ScreenTimeScreen extends StatelessWidget {
  const ScreenTimeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final st = context.watch<ScreenTime>();
    final used = st.usedToday ~/ 60;
    return Scaffold(
      appBar: AppBar(title: const Text('Screen Time')),
      body: ListView(
        children: [
          ListTile(
            title: const Text('Today'),
            trailing: Text(
              _minutes(used == 0 ? 0 : used).replaceFirst('Off', '0 minutes'),
              key: const Key('screen_time_today'),
            ),
          ),
          const Divider(),
          ListTile(
            key: const Key('screen_time_limit'),
            title: const Text('Daily screen time limit'),
            subtitle: const Text('A reminder when you reach it each day'),
            trailing: Text(_minutes(st.dailyLimit)),
            onTap: () => _pick(
              context,
              'Daily limit',
              ScreenTime.limitOptions,
              st.dailyLimit,
              st.setDailyLimit,
            ),
          ),
          ListTile(
            key: const Key('screen_time_break'),
            title: const Text('Take a break reminder'),
            subtitle: const Text('A nudge after scrolling for a while'),
            trailing: Text(_minutes(st.breakEvery)),
            onTap: () => _pick(
              context,
              'Remind me after',
              ScreenTime.breakOptions,
              st.breakEvery,
              st.setBreakEvery,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pick(
    BuildContext context,
    String title,
    List<int> options,
    int current,
    Future<void> Function(int) save,
  ) async {
    final picked = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              for (final m in options)
                ListTile(
                  key: Key('screen_time_option_$m'),
                  title: Text(_minutes(m)),
                  trailing: m == current ? const Icon(Icons.check) : null,
                  onTap: () => Navigator.of(sheet).pop(m),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null) await save(picked);
  }
}
