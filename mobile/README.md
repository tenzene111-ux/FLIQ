# Fliq phone app

Native Flutter app for iPhone and Android. It talks to the same server as the
website (the Next.js app in the repo root), so accounts, videos, likes,
comments and follows are shared between the two.

What's in it today:

- Sign in with email or username (same accounts as the website), stays signed in
- For You and Following feeds: full-screen vertical swiping, videos preload
  one ahead, tap to pause, double-tap to like
- Like, comment, share and follow from the feed; a "Promoted" label on paid posts
- Watch time is reported back so the For You feed learns what you enjoy
- Profiles: photo, follower stats, follow / unfollow, video grid you can swipe
  through, and sign out on your own profile
- LIVE tab: see who's on air, go LIVE from the phone camera (flip camera,
  mute), watch phone-app LIVEs, chat, hearts and gifts.
- Multi-host: viewers ask to join the stage, the host lets them on (up to 3
  guests share a grid), mutes or removes them. Audio rooms: voice only, the
  host plus up to 8 seats, with a ring around whoever is talking.
- PK battles: a host challenges another host for 3, 5 or 10 minutes; both
  rooms see both hosts side by side, a score bar fed by gifts, a countdown,
  each side's top gifters and the winner. Each host's camera is relayed into
  the other room (Agora cross-channel media relay, which Agora must enable). Video runs through
  Agora; the server hands out a short-lived room pass for each room and keeps
  all coins and diamonds

Not yet in the app (still website only): recording and uploading, messages,
notifications, search, buying coins (app-store purchases come next), the
wallet and creator tools. LIVEs started on the website can be chatted in and
gifted from the app, but their video only plays on the website for now.

## Structure

```
lib/
├── core/
│   ├── auth/        # AuthRepository, AuthState, FliqUser
│   ├── config/      # AppConfig: which FLIQ site to talk to
│   ├── data/        # FliqApi: feed, likes, views, comments, profiles, follows
│   ├── models/      # FliqVideo, FliqComment, FliqProfile
│   ├── networking/  # ApiClient: JSON, Bearer token, server error messages
│   └── storage/     # TokenStorage (phone keychain, swappable in tests)
└── features/
    ├── auth/        # Login / sign-up screens
    ├── feed/        # Feed, full-screen video page, comments sheet
    ├── home/        # Bottom navigation (Home, LIVE, Profile)
    ├── live/        # LIVE list, go LIVE, live room (Agora video, chat, gifts)
    └── profile/     # Profile screen
```

## How sign-in works

The app sends `x-fliq-client: mobile` when it signs in, and the server returns
the session token in the response (the website gets it as a cookie instead).
The app keeps the token in the phone's secure storage and sends it as
`Authorization: Bearer <token>` on every request.

## Running it

Point the app at any FLIQ site (defaults to https://fliq-beta.vercel.app):

```
flutter run --dart-define=FLIQ_URL=http://localhost:3000
```

The Android emulator can't reach your computer through `localhost`; use
`http://10.0.2.2:3000` instead. iOS simulator and desktop can use `localhost`.

LIVE needs Agora switched on for the server (Admin → Services → Live rooms).
The app gets the Agora App ID from the server with each room pass, so nothing
extra goes into the app build. Camera LIVE needs a real phone; simulators can
watch but not broadcast reliably.

Playback tip: iPhones can't play the `.webm` demo videos. Once Cloudflare
Stream is switched on (Admin → Services), every video gets an adaptive
stream that plays everywhere, and the app uses it automatically.

## Tests

```
flutter analyze
flutter test
```

The tests use a fake FLIQ server (`test/helpers/fake_server.dart`), so they
run without a network. They also run on every pull request in GitHub Actions.
