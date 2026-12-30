import 'package:flutter/material.dart';

import '../../core/ui/fliq_theme.dart';

/// 1234 → "1.2K", like the website.
String formatCount(int n) {
  if (n >= 1000000)
    return '${(n / 1000000).toStringAsFixed(n >= 10000000 ? 0 : 1)}M'
        .replaceAll('.0M', 'M');
  if (n >= 1000)
    return '${(n / 1000).toStringAsFixed(n >= 10000 ? 0 : 1)}K'.replaceAll(
      '.0K',
      'K',
    );
  return '$n';
}

/// 12500 → "12,500": coins are money, so they're never rounded.
String formatCoins(int n) =>
    '$n'.replaceAllMapped(RegExp(r'(?<=\d)(?=(\d{3})+$)'), (_) => ',');

String timeAgo(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'now';
  if (d.inHours < 1) return '${d.inMinutes}m';
  if (d.inDays < 1) return '${d.inHours}h';
  if (d.inDays < 7) return '${d.inDays}d';
  return '${t.month}/${t.day}';
}

/// Avatar colours: a person without a photo gets one of these soft colours,
/// picked from their name.
const _palettes = <List<Color>>[
  [Color(0xFFFFB26B), Color(0xFFFFA24D)],
  [Color(0xFFF28B6D), Color(0xFFEC7A5A)],
  [Color(0xFF8FD0E8), Color(0xFF7AC2DE)],
  [Color(0xFFF2B632), Color(0xFFE8A81F)],
  [Color(0xFFC6A2EE), Color(0xFFB78EE6)],
  [Color(0xFFF3A6BE), Color(0xFFEC90AD)],
  [Color(0xFF8FD6A8), Color(0xFF78C894)],
  [Color(0xFFB9C4F2), Color(0xFFA4B2EC)],
];

/// Always the same colours for the same name.
List<Color> paletteFor(String seed) {
  var h = 0;
  for (final c in seed.codeUnits) {
    h = ((h << 5) - h + c).toSigned(32);
  }
  return _palettes[h.abs() % _palettes.length];
}

/// Up to two initials: "Alex Rivera" → "AR", "olivia_brown" → "OB".
String initialsOf(String name) {
  final parts = name.split(RegExp(r'[\s_.]+')).where((p) => p.isNotEmpty);
  final s = parts.map((p) => p.characters.first).take(2).join().toUpperCase();
  return s.isEmpty ? '?' : s;
}

/// Round profile picture, like the website's: the photo, or initials on a
/// colour gradient. [ring] adds the brand-gradient ring.
class Avatar extends StatelessWidget {
  const Avatar({
    super.key,
    required this.url,
    required this.name,
    this.size = 40,
    this.ring = false,
    this.verified = false,
  });
  final String? url;
  final String name;
  final double size;
  final bool ring;
  final bool verified;

  @override
  Widget build(BuildContext context) {
    final colors = paletteFor(name);
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: colors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: Text(
          initialsOf(name),
          style: TextStyle(
            color: const Color(0xFF16181B),
            fontWeight: FontWeight.w600,
            fontSize: size * 0.36,
          ),
        ),
      ),
    );
    Widget face = ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: url == null
            ? fallback
            : Image.network(
                url!,
                fit: BoxFit.cover,
                width: size,
                height: size,
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
    );
    if (ring) {
      face = Container(
        width: size,
        height: size,
        padding: const EdgeInsets.all(2.5),
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          gradient: FliqColors.ring,
        ),
        child: Container(
          padding: const EdgeInsets.all(2),
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            color: FliqColors.background,
          ),
          child: ClipOval(
            child: url == null
                ? fallback
                : Image.network(
                    url!,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => fallback,
                  ),
          ),
        ),
      );
    }
    if (!verified) return face;
    final badge = size * 0.28 < 14 ? 14.0 : size * 0.28;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          face,
          Positioned(
            right: -1,
            bottom: -1,
            child: Container(
              decoration: const BoxDecoration(
                color: FliqColors.background,
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.verified, color: FliqColors.cyan, size: badge),
            ),
          ),
        ],
      ),
    );
  }
}
