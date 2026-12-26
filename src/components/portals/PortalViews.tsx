import Link from "next/link";

// Read-only views for FLIQ PORTALS' public pages (fliqapp.app/p/<code> and
// /j/<code>). Server components: no state, no scripts. The app opens these
// links itself; this page is what a browser shows.

export interface PortalPerson { username: string; displayName: string; avatarUrl: string | null }
export interface PortalTarget {
  kind: string;
  id: string;
  title: string;
  subtitle: string;
  imageUrl: string | null;
  startsAt?: string | null;
  open: Record<string, unknown>;
}
export interface PortalCardData {
  code: string;
  kind: string;
  title: string;
  note: string | null;
  owner: PortalPerson | null;
  url: string;
  can: { ok: boolean; action: string | null; reason: string | null };
  target: PortalTarget | null;
}

const KIND_LABEL: Record<string, string> = {
  video: "Video",
  profile: "Creator",
  chat: "Group chat",
  community: "Community",
  live: "LIVE",
  event: "Event",
  interactive: "Interactive story",
  capsule: "Time capsule",
};

/** An Android intent that opens the FLIQ app at this link, or stays on the page. */
export function appLink(url: string) {
  const u = new URL(url);
  return `intent://${u.host}${u.pathname}${u.search}#Intent;scheme=https;package=com.fliq.fliq_mobile;S.browser_fallback_url=${encodeURIComponent(url)};end`;
}

/** Where the same thing lives on the website, when it has a page. */
function webPath(t: PortalTarget | null) {
  if (!t) return null;
  if ((t.kind === "video" || t.kind === "interactive") && typeof t.open.videoId === "string") return `/video/${t.open.videoId}`;
  if (t.kind === "profile" && typeof t.open.username === "string") return `/profile/${t.open.username}`;
  if ((t.kind === "live" || t.kind === "event") && typeof t.open.liveId === "string") return `/live/${t.open.liveId}`;
  return null;
}

export function PortalMessage({ title, text }: { title: string; text: string }) {
  return (
    <div className="px-4 py-10 text-center">
      <p className="text-white text-lg font-bold">{title}</p>
      <p className="text-muted text-sm mt-2">{text}</p>
    </div>
  );
}

export function PortalCard({ p, step }: { p: PortalCardData; step?: string }) {
  const web = webPath(p.target);
  return (
    <div className="rounded-2xl border border-white/10 bg-surface-2/60 overflow-hidden">
      {p.target?.imageUrl ? (
        // eslint-disable-next-line @next/next/no-img-element
        <img src={p.target.imageUrl} alt="" className="w-full h-44 object-cover bg-surface-2" />
      ) : null}
      <div className="p-4 flex flex-col gap-2">
        <p className="text-xs font-semibold tracking-wide text-primary">
          {step ? `${step} · ` : ""}
          {KIND_LABEL[p.kind] ?? "Portal"}
        </p>
        <p className="text-white text-lg font-bold">{p.title}</p>
        {p.target ? <p className="text-muted text-sm">{p.target.subtitle}</p> : null}
        {p.note ? <p className="text-white/90 text-sm">{p.note}</p> : null}
        {p.target?.startsAt && p.can.action === "wait" ? (
          <p className="text-muted-2 text-xs">Starts {new Date(p.target.startsAt).toLocaleString("en-GB", { dateStyle: "medium", timeStyle: "short" })}</p>
        ) : null}
        {!p.can.ok && p.can.reason ? <p className="text-muted text-sm">{p.can.reason}</p> : null}
        {p.owner ? (
          <p className="text-muted-2 text-xs">
            Portal by <Link href={`/profile/${p.owner.username}`} className="text-white">@{p.owner.username}</Link>
          </p>
        ) : null}
        <div className="flex gap-2 pt-2">
          <a href={appLink(p.url)} className="flex-1 text-center rounded-xl bg-primary text-white font-semibold py-2.5">
            Open in the FLIQ app
          </a>
          {web && p.can.ok ? (
            <Link href={web} className="rounded-xl border border-white/15 text-white font-semibold px-4 py-2.5">
              Open here
            </Link>
          ) : null}
        </div>
      </div>
    </div>
  );
}
