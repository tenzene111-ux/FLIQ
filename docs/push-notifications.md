# Push notifications (Phase 5)

Phones get a notification for new messages, likes, comments, followers and
LIVEs, even when the app is closed. It uses Firebase Cloud Messaging (free).

## How it works

1. After sign-in the phone app asks permission, gets its Firebase push token and
   sends it to `POST /api/push/devices` (saved in `PushDevice`). Signing out
   removes it (`DELETE /api/push/devices`).
2. When a `Notification` or `Message` row is saved, a database trigger calls the
   website at `POST /api/push/hook` through Supabase's `pg_net`, with only the
   row's id and a shared secret (stored in `PushHook`). It only calls when
   someone concerned has a phone registered, and never for the sender or a
   muted chat.
3. The website reads the details and sends the push with the Firebase key
   (`src/lib/push.ts`). Phones Firebase no longer knows are forgotten.

Because it runs in the database, pushes cover every writer: website, the API on
AWS, and scripts. Tapping a message push opens that chat; other pushes open the
Inbox.

## Setup

1. https://console.firebase.google.com → **Create a project** `FLIQ` (Google
   Analytics off).
2. Add an **Android** app with package name `com.fliq.fliq_mobile`; download
   `google-services.json`. Its values go into the app build (see below).
3. **Project settings → Service accounts → Generate new private key**. Paste the
   whole downloaded file into the Vercel variable `FIREBASE_SERVICE_ACCOUNT`
   (Production and Preview), then redeploy.
4. **Admin → Services → Push notifications → Check it works.** This proves the
   key and tells the database where to send push calls (fills `PushHook`).
5. iPhone: needs an Apple Developer account. Add an **iOS** app
   (`com.fliq.fliqMobile`) in Firebase and upload an APNs key under
   **Project settings → Cloud Messaging**.

## App build settings

The Android values of the FLIQ Firebase project (`fliq-b355e`) are built into
the app (`mobile/lib/core/push/push_messaging.dart`). Override them, or add the
iPhone app id, at build time (values from `google-services.json` /
`GoogleService-Info.plist`):

```
--dart-define=FIREBASE_PROJECT_ID=<project_info.project_id>
--dart-define=FIREBASE_SENDER_ID=<project_info.project_number>
--dart-define=FIREBASE_API_KEY=<client[0].api_key[0].current_key>
--dart-define=FIREBASE_ANDROID_APP_ID=<client[0].client_info.mobilesdk_app_id>
--dart-define=FIREBASE_IOS_APP_ID=<from GoogleService-Info.plist GOOGLE_APP_ID>
```

These are not secrets (they ship inside every app). The server key is.

## Tests

`scripts/test/fake-fcm.mjs` stands in for Google and Firebase;
`scripts/test/push-check.mjs` checks registration, the trigger (with a fake
`net.http_post`), the hook secret, the push contents and cleanup.
