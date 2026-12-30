// The Privacy Policy and Terms of Service, shown in Settings and on the public
// /privacy and /terms pages (app stores link to those).

export const LEGAL_UPDATED = "13 December 2026";

function Section({ title, children }: { title: string; children: React.ReactNode }) {
  return (
    <div>
      <h2 className="text-white text-sm font-semibold mb-1">{title}</h2>
      <div className="flex flex-col gap-2">{children}</div>
    </div>
  );
}

export function PrivacyPolicyText() {
  return (
    <div className="px-4 pb-10 flex flex-col gap-4 text-sm text-muted leading-relaxed">
      <p className="text-muted-2 text-xs">Last updated: {LEGAL_UPDATED}</p>
      <Section title="Who we are">
        <p>
          FLIQ is a short-video and LIVE app, on the web and on Android and iPhone. This policy explains what we
          collect, why, who helps us run FLIQ, and the choices you have.
        </p>
      </Section>
      <Section title="What we collect">
        <p>
          <b>Account details:</b> email, username, display name, a scrambled (hashed) password, and anything you add to
          your profile, such as a photo or bio.
        </p>
        <p>
          <b>What you post and send:</b> videos, photos, captions, comments, messages, LIVE chat, gifts and reports.
        </p>
        <p>
          <b>How you use FLIQ:</b> views and watch time, likes, follows, shares and searches. We use these to build your
          For You feed and to show creators their analytics.
        </p>
        <p>
          <b>Device details:</b> a push notification token if you allow notifications, the type of device, and the IP
          address of each request, which we use for security and to stop abuse.
        </p>
        <p>
          <b>Money:</b> coin purchases and creator payouts are handled by Stripe. We keep a record of amounts and
          dates, never your full card or bank details.
        </p>
      </Section>
      <Section title="How we use it">
        <p>
          To run FLIQ: sign you in, show and deliver videos and LIVE rooms, personalise your feed, send notifications
          you asked for, process gifts and payouts, keep FLIQ safe (spam and abuse checks, reviewing reports) and fix
          problems.
        </p>
      </Section>
      <Section title="Who helps us run FLIQ">
        <p>We share data only with services that run FLIQ for us, and only what each one needs:</p>
        <p>
          Supabase (database and sign-in, Mumbai), Amazon Web Services (app servers, Mumbai), Vercel (website),
          Cloudflare (storing and streaming videos and photos), Upstash (short-lived LIVE room data), Agora (LIVE
          video and audio), Google Firebase (push notifications), Stripe (payments and payouts) and OpenAI (automatic
          captions and safety checks on posts, when switched on).
        </p>
        <p>We never sell your personal data.</p>
      </Section>
      <Section title="Who can see what">
        <p>
          Public videos, your profile and your comments can be seen by anyone. Private accounts, &quot;friends
          only&quot; videos and messages are limited to the people you choose. Admins can see reported content to keep
          FLIQ safe.
        </p>
      </Section>
      <Section title="Your choices">
        <p>
          You can edit your profile, make your account private, turn notifications off, block or report people, and
          delete your account at any time in Settings → Delete account, in the app or on the website. Deleting your
          account permanently removes your profile, videos, comments, messages and sign-in. Records we must keep for
          payments or to answer legal requests may be kept for as long as the law requires.
        </p>
      </Section>
      <Section title="Age">
        <p>
          FLIQ is not for children under 13. Earning money (gifts and payouts) is only for people 18 or older.
        </p>
      </Section>
      <Section title="Contact">
        <p>
          Questions or requests about your data: use Settings → Report a problem in the app or on the website.
        </p>
      </Section>
    </div>
  );
}

export function TermsText() {
  return (
    <div className="px-4 pb-10 flex flex-col gap-4 text-sm text-muted leading-relaxed">
      <p className="text-muted-2 text-xs">Last updated: {LEGAL_UPDATED}</p>
      <Section title="1. Using FLIQ">
        <p>
          By creating an account or using FLIQ you agree to these terms and to our Privacy Policy. You must be at least
          13 years old, and 18 or older to earn money on FLIQ.
        </p>
      </Section>
      <Section title="2. Your content">
        <p>
          You keep ownership of what you post. By posting, you let FLIQ host, show and share it within FLIQ so others
          can watch it, until you delete it.
        </p>
      </Section>
      <Section title="3. Acceptable use">
        <p>
          Don&apos;t post content that is illegal, harassing, hateful, sexual content involving minors, or that
          infringes others&apos; rights, and don&apos;t spam or try to break FLIQ. We may remove content or suspend
          accounts that break these rules.
        </p>
      </Section>
      <Section title="4. Coins, gifts and diamonds">
        <p>
          Coins are bought to send gifts in LIVE rooms and can&apos;t be exchanged for money. Creators receive diamonds
          from gifts and, once they meet the creator requirements, can cash out their share in Bhutanese ngultrum (Nu.). Creators pay
          the bank fee and any tax on what they cash out. Coins and
          diamonds have no value outside FLIQ.
        </p>
      </Section>
      <Section title="5. Safety and moderation">
        <p>
          Reports are reviewed. Repeated or serious violations can lead to suspension or a permanent ban.
        </p>
      </Section>
      <Section title="6. Ending your account">
        <p>
          You can deactivate or delete your account at any time in Settings. We may suspend accounts that break these
          terms.
        </p>
      </Section>
      <Section title="7. Disclaimers">
        <p>
          FLIQ is provided &quot;as is&quot; without warranties of any kind. We are not responsible for content posted
          by users.
        </p>
      </Section>
    </div>
  );
}
