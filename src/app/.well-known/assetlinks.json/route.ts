// Android App Links: lets the FLIQ app open fliqapp.app links (videos and
// profiles) itself instead of the browser. Android checks this file once when
// the app is installed.
//
// The first fingerprint is the shared test key that signs the GitHub test
// apps. Add the Google Play app-signing key's SHA-256 (Play Console → Test and
// release → App integrity) to ANDROID_APP_SHA256 in Vercel, comma-separated.

const PACKAGE = "com.fliq.fliq_mobile";
const TEST_KEY = "B1:CD:38:B1:78:F9:67:08:88:31:0E:9F:4E:97:15:E1:A1:B7:00:D6:36:10:5A:83:95:30:FC:E7:D5:F8:A4:98";

export function GET() {
  const extra = (process.env.ANDROID_APP_SHA256 || "")
    .split(",")
    .map((s) => s.trim().toUpperCase())
    .filter((s) => /^([0-9A-F]{2}:){31}[0-9A-F]{2}$/.test(s));
  const fingerprints = [...new Set([TEST_KEY, ...extra])];
  return Response.json(
    [
      {
        relation: ["delegate_permission/common.handle_all_urls"],
        target: { namespace: "android_app", package_name: PACKAGE, sha256_cert_fingerprints: fingerprints },
      },
    ],
    { headers: { "Cache-Control": "public, max-age=3600" } }
  );
}
