# Big gift animations

Large (1,000+ coins) and legendary (10,000+) gifts can play a full-screen
transparent video with sound. Small and medium gifts use Lottie files.

MP4 can't carry transparency, so a gift file is 1080 x 1280 and holds two
pictures: the gift (720 x 1280) on the left and its transparency (360 x 640,
white = solid) at the top right. The website puts them together with WebGL
(`src/components/live/GiftVideo.tsx`), the app with a shader
(`mobile/shaders/gift_alpha.frag`). The app needs Flutter's Impeller renderer;
phones without it, and any file that fails to play, get the built-in effect.

## From a source file to a gift

```bash
# A designer's file with transparency (ProRes 4444 or a PNG sequence)
node scripts/gift-video.mjs dragon.mov dragon.mp4
node scripts/gift-video.mjs frames/%04d.png dragon.mp4 --sound roar.m4a

# An AI video on pure black, plus its cut-out so dark parts stay solid
node scripts/gift-video.mjs dragon-black.mp4 dragon.mp4 --matte dragon-cutout.mp4
```

Dark but solid things (a wooden bowl, black metal) always need the cut-out:
black removal alone makes them see-through. Landscape clips are shown whole
across the screen, so make gifts in 9:16; `--zoom 1.5` helps an existing one.

Then Admin → Gifts → Animation → Upload, and press Play to check it. Files must
be under 4 MB, which leaves good quality for gifts up to about 8 seconds. When
files are stored on R2, its CORS policy must allow `GET` (see
`docs/direct-uploads.md`).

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
