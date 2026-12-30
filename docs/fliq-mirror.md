# FLIQ MIRROR

A creator's public content shown as a 3D space visitors can walk through.

## What it is
- Every creator has a space at `GET /api/mirror/u/:username`. Until they customise it, it shows their newest 8 public videos in the Gallery template.
- Four reusable templates: **gallery** (a room with a centrepiece on the far wall), **studio** (a curved wall), **garden** (two rings around a centrepiece), **orbit** (a circle under stars). Six colour themes.
- Objects: the creator's own published videos, their collections, published Create together projects they're part of, and communities they own or run. Up to 16, the first is the centrepiece.
- Each viewer only gets what they may see (video privacy, private accounts, blocks). Hidden things are dropped silently.

## App
- Profile: the 3D button next to Share. Create → My 3D space. Settings → My 3D space (Mirror).
- 3D view (`mirror_engine.dart` + `mirror_3d_view.dart`): drawn by Flutter itself with perspective transforms, no 3D engine or downloads. Drag sideways to look, up/down or pinch to walk, tap to fly to a panel, tap again to open it. Arrows for a guided tour. Panels behind you or far away aren't drawn; images are decoded small (360 px).
- 2D view: a grid, used when the phone asks for reduced motion, or via the toggle.
- Editor: template, theme, title, welcome, on/off, pick and reorder items. Title and welcome go through the safety check.

## Server
- Tables `Mirror` (settings + items JSON + visit/tap counters) and `MirrorVisit` (one per viewer per day). Migration `20261225060000_fliq_mirror`.
- Shared handlers `src/lib/mirror-handlers.ts`, owned by the AWS API (`/api/mirror`).
- Routes: `GET/PUT /mirror/me`, `GET /mirror/u/:username`, `POST …/visit`, `POST …/tap`, `GET …/collections/:id`.
- Checks: `scripts/test/mirror-check.mjs` (CI on website and API).
