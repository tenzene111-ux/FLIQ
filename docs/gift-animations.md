# Big gift animations

Large (1,000+ coins) and legendary (10,000+) gifts can play a full-screen
transparent video with sound. Small and medium gifts use Lottie files; giving
one a video makes it play as Large (`giftTier` in `src/lib/gift-tiers.ts`).

MP4 can't carry transparency, so a gift file is 1296 x 1536 and holds two
pictures: the gift (864 x 1536) on the left and its transparency (432 x 768,
white = solid) at the top right. Older 1080 x 1280 files have the same
proportions and still play. The website puts them together with WebGL
(`src/components/live/GiftVideo.tsx`), the app with a shader
(`mobile/shaders/gift_alpha.frag`). The app needs Flutter's Impeller renderer;
phones without it, and any file that fails to play, get the built-in effect.

## From a source file to a gift

**A video on a pure black background** (Higgsfield, Kling and so on) goes in as
it is: Admin → Gifts → Animation → Upload, in Chrome on a computer, up to 15
seconds. The page makes the background see-through before it uploads, which
takes a minute or more, then plays the result for you to accept. It is all done in the
browser (`src/lib/gift-convert.ts`):

- By default ("Whole gift") everything inside a smooth outline around the lit
  parts stays solid, so a black pot or dark wood gets no holes. A soft dark edge
  shows around it, because dark objects can't be told from a black background
  exactly.
- "Whole video" keeps every pixel, black background too, so it looks just like
  the original and hides the LIVE while it plays.
- "See-through" keeps only the main object and bright, colourful parts solid,
  and lets glow and sparkles shine over the LIVE. A small model (U²-Net-P,
  `public/models/u2netp.onnx`, Apache-2.0) finds the object. Good for bright
  things; dark ones can get holes.
- Portrait videos fill the screen. Wide ones are zoomed as far as they can be
  without cutting off anything solid, so 9:16 still gives a bigger, sharper gift.
- A scene that fills the screen (mountains, clouds) stays solid from edge to
  edge, and melts away over half a second when the video goes to black. Short
  flashes stay see-through. So a gift can open with a full-screen scene and end
  with its subject over the LIVE.
- The preview shows gifts on black, or over a sample LIVE.
- The result is compressed with x264 (FFmpeg's WebAssembly build, GPL, 35 MB,
  loaded from jsDelivr by `src/lib/gift-press.worker.ts`), because browsers' own
  encoders smear fine detail at this size. If it can't load, the browser's
  encoder is used and the gift is a little softer.
- No background is refused. The page plays the result, says how long it hides
  the LIVE, and uploads it only after "Use this gift".

**A designer's file with transparency** (ProRes 4444 or a PNG sequence), or a
video with its own cut-out, goes through the script first:

```bash
node scripts/gift-video.mjs dragon.mov dragon.mp4
node scripts/gift-video.mjs frames/%04d.png dragon.mp4 --sound roar.m4a
node scripts/gift-video.mjs dragon-black.mp4 dragon.mp4 --matte dragon-cutout.mp4
```

Finished gift files must be under 9.5 MB; the page makes about 8 MB
for 10 seconds. Files over 4 MB are sent in parts, because Vercel refuses
bigger requests (`src/app/api/admin/gifts/upload/parts`). That needs R2.
Gifts don't get sharper than their original, so convert finals, not 480p drafts. When files are stored on R2, its CORS policy must allow
`GET` (see `docs/direct-uploads.md`).

## Making one with an AI video tool

Ask for a **pure black background**: fire, glow and sparkles then turn
see-through cleanly, which a cut-out tool alone does badly. Keep the camera
still, the subject inside the frame, and start and end on empty black so the
gift arrives and leaves instead of popping. Check stills first, then a
low-resolution draft for the movement, then the final 1080p.

First gift, the golden dragon (9:16, 6 seconds, 1080p, high bitrate, sound on):

> Still: Full-body Bhutanese-style thunder dragon made of polished gold,
> long serpentine body in an S-curve filling a vertical frame, jewel-like
> glowing amber eyes, ruby and turquoise inlays on the scales, flowing mane of
> golden fire, bright rim light from every side so no part falls into shadow.
> Premium 3D game render, crisp detail. Isolated on a pure solid black #000000
> background, no floor, no clouds, no text, generous empty margin around it.

> Video: Fixed camera, no cuts, pure solid black #000000 background the whole
> time. Second 0: empty black. A streak of golden sparks rises from the bottom
> and bursts into the golden dragon from the reference image. It spirals up
> through the frame, scales catching the light, then turns to face the camera
> at the centre, opens its jaws and roars a wide burst of golden fire and
> embers at second 4. It coils into a ring of light that dissolves into gold
> sparkles, and the frame is empty black again at second 6. The dragon stays
> inside the frame. Sound: rising shimmer, deep roar with a thunder crack at
> second 4, sparkling chime tail. No music, no voices, no text.
