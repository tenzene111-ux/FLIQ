import 'package:flutter/material.dart';

/// FLIQ's coin, used everywhere coins are shown.
class CoinIcon extends StatelessWidget {
  const CoinIcon({super.key, this.size = 18});

  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/coin/coin.png',
    width: size,
    height: size,
    filterQuality: FilterQuality.medium,
    semanticLabel: 'coins',
  );
}

/// The coin followed by [text], such as a balance.
class CoinText extends StatelessWidget {
  const CoinText(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final size =
        (style?.fontSize ?? DefaultTextStyle.of(context).style.fontSize ?? 14) *
        1.25;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CoinIcon(size: size),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            text,
            style: style,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

/// Chhertum (100 = Nu. 1) as "Nu. 1,250" or "Nu. 0.50". Matches formatMoney
/// in src/lib/money-rules.ts.
String money(int chhertum) {
  final whole = (chhertum ~/ 100).toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+$)'),
    (_) => ',',
  );
  final rest = chhertum % 100;
  return rest == 0
      ? 'Nu. $whole'
      : 'Nu. $whole.${rest.toString().padLeft(2, '0')}';
}
