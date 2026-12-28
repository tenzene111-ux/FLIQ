#include <flutter/runtime_effect.glsl>

// Transparent gift videos. Phone video files can't carry transparency, so a
// gift file holds two pictures side by side: the gift itself in the left two
// thirds, and its transparency at half size at the top right (white = solid,
// black = see-through). Made by scripts/gift-video.mjs, drawn by
// lib/features/live/gift_video.dart; the website's copy is GiftVideo.tsx.

uniform vec2 u_size; // set by Flutter: the drawn video, in pixels
uniform float u_zoom; // box width / gift width when the gift fills the height
uniform sampler2D u_video; // set by Flutter: the drawn video

out vec4 frag_color;

void main() {
  vec2 uv = FlutterFragCoord().xy / u_size;
  // Where this pixel is in the gift, which fills the height and is centred.
  vec2 p = vec2((uv.x - 0.5) * u_zoom + 0.5, uv.y);
  float inside = step(0.0, p.x) * step(p.x, 1.0);

  // Half a pixel of margin keeps the two pictures from bleeding together.
  vec2 edge = 0.5 / u_size;
  vec2 at_color = vec2(clamp(p.x * 2.0 / 3.0, edge.x, 2.0 / 3.0 - edge.x), p.y);
  vec2 at_alpha = vec2(
    clamp(2.0 / 3.0 + p.x / 3.0, 2.0 / 3.0 + edge.x, 1.0 - edge.x),
    clamp(p.y * 0.5, edge.y, 0.5 - edge.y)
  );
#if defined(IMPELLER_TARGET_OPENGLES) && !defined(IMPELLER_OPENGLES_UNFLIPPED_DEPRECATED)
  at_color.y = 1.0 - at_color.y;
  at_alpha.y = 1.0 - at_alpha.y;
#endif

  // Compression leaves faint noise in the black areas; drop it.
  float alpha = clamp((texture(u_video, at_alpha).g - 0.02) / 0.96, 0.0, 1.0);
  // The picture is stored already multiplied by its transparency.
  vec3 color = min(texture(u_video, at_color).rgb, vec3(alpha));
  frag_color = vec4(color, alpha) * inside;
}
