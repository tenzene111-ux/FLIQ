import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'fliq_theme.dart';

/// FLIQ's own thin line icons (the "Glass" look). Drawn on a 24 x 24 grid.
enum FliqGlyph {
  home(
    '<path d="M3.5 10.2 12 3.5l8.5 6.7V19a1.5 1.5 0 0 1-1.5 1.5h-4.2v-5.6H9.2v5.6H5A1.5 1.5 0 0 1 3.5 19z"/>',
  ),
  discover(
    '<circle cx="12" cy="12" r="8.8"/><path d="m15.6 8.4-2 5.2-5.2 2 2-5.2z"/>',
  ),
  plus('<path d="M12 5v14M5 12h14"/>'),
  chat(
    '<path d="M20.5 11.6a8.3 8.3 0 0 1-12.2 7.3L3.5 20.5l1.6-4.6a8.3 8.3 0 1 1 15.4-4.3z"/>',
  ),
  user(
    '<circle cx="12" cy="8.2" r="4"/><path d="M4.5 20.5a7.5 7.5 0 0 1 15 0"/>',
  ),
  heart(
    '<path d="M12 20.3s-7.6-4.6-9.2-9.4C1.6 7.4 3.8 4.2 7.1 4.2c2 0 3.6 1.1 4.9 2.9 1.3-1.8 2.9-2.9 4.9-2.9 3.3 0 5.5 3.2 4.3 6.7-1.6 4.8-9.2 9.4-9.2 9.4z"/>',
  ),
  comment(
    '<path d="M5.5 4.5h13a2 2 0 0 1 2 2v8.5a2 2 0 0 1-2 2H10l-4.5 3.5V17a2 2 0 0 1-2-2V6.5a2 2 0 0 1 2-2z"/><path d="M8 9.5h8M8 12.8h5"/>',
  ),
  share(
    '<path d="M13.5 4.5 21 11l-7.5 6.5v-3.7c-5.2 0-8.3 1.7-10.5 5.2.5-6.2 3.7-10 10.5-10.8z"/>',
  ),
  bookmark(
    '<path d="M6.5 3.5h11a1 1 0 0 1 1 1v16l-6.5-4.2-6.5 4.2v-16a1 1 0 0 1 1-1z"/>',
  ),
  repost(
    '<path d="m17 3 3.5 3.5L17 10"/><path d="M3.5 11V9.5a3 3 0 0 1 3-3h14"/><path d="m7 21-3.5-3.5L7 14"/><path d="M20.5 13v1.5a3 3 0 0 1-3 3h-14"/>',
  ),
  bell(
    '<path d="M6 9.5a6 6 0 1 1 12 0c0 5.5 2.5 7 2.5 7h-17S6 15 6 9.5z"/><path d="M10 20a2.2 2.2 0 0 0 4 0"/>',
  ),
  search('<circle cx="11" cy="11" r="6.8"/><path d="m20 20-4-4"/>'),
  qr(
    '<rect x="3.5" y="3.5" width="6.5" height="6.5" rx="1.5"/><rect x="14" y="3.5" width="6.5" height="6.5" rx="1.5"/><rect x="3.5" y="14" width="6.5" height="6.5" rx="1.5"/><path d="M14 14h2.5v2.5M20.5 14v.01M14 20.5h.01M17.2 17.2v3.3h3.3v-3"/>',
  ),
  stats('<path d="M5.5 20v-6M12 20V5M18.5 20v-9.5"/>'),
  settings(
    '<circle cx="12" cy="12" r="3"/><path d="M12 2.8l1.6 2.3 2.7-.7.7 2.7 2.3 1.6-1.2 2.5 1.2 2.5-2.3 1.6-.7 2.7-2.7-.7L12 21.2l-1.6-2.3-2.7.7-.7-2.7-2.3-1.6L5.9 12 4.7 9.5 7 7.9l.7-2.7 2.7.7z"/>',
  ),
  close('<path d="M6 6l12 12M18 6 6 18"/>'),
  edit(
    '<path d="M4 20h4L19.2 8.8a2.3 2.3 0 0 0-3.2-3.2L4.8 16.8z"/><path d="m14.5 7 2.5 2.5"/>',
  ),
  more(
    '<circle cx="5" cy="12" r="1.2" fill="#fff"/><circle cx="12" cy="12" r="1.2" fill="#fff"/><circle cx="19" cy="12" r="1.2" fill="#fff"/>',
  );

  const FliqGlyph(this.shapes);
  final String shapes;

  /// Glyphs that also look right filled in (liked, saved, selected).
  bool get canFill =>
      this != plus &&
      this != repost &&
      this != more &&
      this != stats &&
      this != close &&
      this != qr;
}

/// One [FliqGlyph], white lines tinted [color] (or the brand [gradient]).
class FliqIcon extends StatelessWidget {
  const FliqIcon(
    this.glyph, {
    super.key,
    this.size = 26,
    this.color = Colors.white,
    this.strokeWidth = 2.0,
    this.filled = false,
    this.gradient,
    this.shadow = false,
  });

  final FliqGlyph glyph;
  final double size;
  final Color color;
  final double strokeWidth;
  final bool filled;
  final Gradient? gradient;

  /// A soft dark shadow so the icon reads over bright video.
  final bool shadow;

  static final _cache = <String, String>{};

  String _svg() {
    final fill = filled && glyph.canFill ? '#fff' : 'none';
    final key = '${glyph.name}|$fill|$strokeWidth';
    return _cache[key] ??=
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" '
        'fill="$fill" stroke="#fff" stroke-width="$strokeWidth" '
        'stroke-linecap="round" stroke-linejoin="round">${glyph.shapes}</svg>';
  }

  @override
  Widget build(BuildContext context) {
    Widget icon = SvgPicture.string(
      _svg(),
      width: size,
      height: size,
      colorFilter: gradient == null
          ? ColorFilter.mode(color, BlendMode.srcIn)
          : null,
    );
    if (gradient != null) {
      icon = ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (r) => gradient!.createShader(r),
        child: icon,
      );
    }
    if (shadow) {
      icon = DecoratedBox(
        decoration: const BoxDecoration(
          boxShadow: [
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 14,
              spreadRadius: -2,
            ),
          ],
          shape: BoxShape.circle,
        ),
        child: icon,
      );
    }
    return ExcludeSemantics(child: icon);
  }
}

/// The Glass look's accent gradient for icons and glows.
const fliqGlassGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [Color(0xFFA855F7), FliqColors.pink, FliqColors.cyan],
  stops: [0, 0.55, 1],
);
