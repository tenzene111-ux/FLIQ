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

Not yet in the app (still website only): recording and uploading, messages,
LIVE, notifications, search, the wallet and creator tools.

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
    ├── home/        # Bottom navigation (Home, Profile)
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
