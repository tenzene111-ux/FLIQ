import Link from "next/link";

export const metadata = { title: "Delete your FLIQ account" };

// Google Play asks for a web page that explains how to delete an account.
export default function PublicDeleteAccountPage() {
  return (
    <div className="px-4 pb-10 flex flex-col gap-4 text-sm text-muted leading-relaxed">
      <h1 className="text-white text-lg font-bold">Delete your FLIQ account</h1>
      <p>You can delete your FLIQ account yourself at any time:</p>
      <ol className="list-decimal pl-5 flex flex-col gap-1">
        <li>
          <b>In the app:</b> open your profile, tap the settings icon, then <b>Delete account</b>.
        </li>
        <li>
          <b>On the website:</b>{" "}
          <Link href="/settings/delete-account" className="text-white underline">
            sign in and open Settings → Delete account
          </Link>
          .
        </li>
      </ol>
      <p>
        Deleting your account permanently removes your profile, videos, photos, comments, likes, follows, messages
        and sign-in. It can&apos;t be undone. Records of payments and payouts may be kept for as long as the law
        requires.
      </p>
      <p>
        Can&apos;t sign in? Use <b>Forgot password</b> on the sign-in screen first, then delete the account.
      </p>
    </div>
  );
}
