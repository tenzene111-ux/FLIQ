/// 2-step verification: a code after the password.
enum TwoStepMethod { app, email, backup }

/// What the server asks for once the password is right.
class TwoStepAsk {
  const TwoStepAsk({
    required this.ticket,
    required this.methods,
    required this.email,
  });

  /// Proves the password was right; works for 10 minutes.
  final String ticket;
  final List<TwoStepMethod> methods;

  /// Partly hidden, like a***@gmail.com.
  final String email;

  static List<TwoStepMethod> methodsFrom(Object? json) => [
    for (final m in TwoStepMethod.values)
      if (json is List && json.contains(m.name)) m,
  ];

  static TwoStepAsk? fromJson(Object? json) {
    if (json is! Map || json['ticket'] is! String) return null;
    return TwoStepAsk(
      ticket: json['ticket'] as String,
      methods: methodsFrom(json['methods']),
      email: (json['email'] as String?) ?? 'your email',
    );
  }
}

class TwoStepRequired implements Exception {
  const TwoStepRequired(this.ask);
  final TwoStepAsk ask;
}

/// The account's 2-step settings.
class TwoStepStatus {
  const TwoStepStatus({
    required this.on,
    required this.methods,
    required this.backupCodesLeft,
    required this.hasPassword,
    required this.emailAvailable,
    required this.email,
  });

  factory TwoStepStatus.fromJson(Map<String, dynamic> j) => TwoStepStatus(
    on: j['on'] == true,
    methods: TwoStepAsk.methodsFrom(j['methods']),
    backupCodesLeft: (j['backupCodesLeft'] as num?)?.toInt() ?? 0,
    hasPassword: j['hasPassword'] == true,
    emailAvailable: j['emailAvailable'] == true,
    email: (j['email'] as String?) ?? '',
  );

  final bool on;
  final List<TwoStepMethod> methods;
  final int backupCodesLeft;

  /// False for accounts that only sign in with Google or Apple.
  final bool hasPassword;
  final bool emailAvailable;
  final String email;
}
