import { isR2Enabled, r2PublicUrl } from "@/lib/r2";

// FLIQ CO-CREATE rules that don't touch the database: what a project's edit
// may contain, how two people's changes made at the same time are merged,
// and the one-line summaries shown in the version history.
//
// A project's edit ("doc") is the phone editor's draft as JSON, with every
// file (clips, sound, voice-over, read-aloud text) as a link to an upload in
// R2's cocreate/ folder, so each member's phone can fetch them.

export const PERMISSIONS = ["owner", "editor", "commenter", "viewer"] as const;
export type Permission = (typeof PERMISSIONS)[number];
export const INVITE_PERMISSIONS = ["editor", "commenter", "viewer"] as const;

export const MAX_MEMBERS = 10; // the owner included (FLIQ DNA credits up to 10 people)
export const MAX_DOC_BYTES = 256 * 1024;
export const EDITING_NOW_MS = 40_000;

export const canEdit = (p: string | null | undefined) => p === "owner" || p === "editor";
export const canComment = (p: string | null | undefined) => p === "owner" || p === "editor" || p === "commenter";

type Json = null | boolean | number | string | Json[] | { [k: string]: Json };
export type Doc = { [k: string]: Json };

/** Same JSON, whatever the key order. */
export function stable(v: unknown): string {
  if (Array.isArray(v)) return `[${v.map(stable).join(",")}]`;
  if (v && typeof v === "object") {
    const o = v as Record<string, unknown>;
    return `{${Object.keys(o)
      .filter((k) => o[k] !== undefined)
      .sort()
      .map((k) => `${JSON.stringify(k)}:${stable(o[k])}`)
      .join(",")}}`;
  }
  return JSON.stringify(v ?? null);
}
const same = (a: unknown, b: unknown) => stable(a) === stable(b);

/** Lists whose items carry an id, merged item by item (the rest are merged as a whole). */
const ID_LISTS = new Set(["texts", "stickers"]);

const LABELS: [RegExp, string][] = [
  [/^(basePath|baseSeconds|baseHasAudio|clips|transition|stitchSeconds|recorded)$/, "the clips"],
  [/^(trimStart|trimEnd)$/, "the trim"],
  [/^texts$/, "text"],
  [/^stickers$/, "stickers"],
  [/^(sound|soundPath|soundStart|soundOffset|soundVolume|soundFadeIn|soundFadeOut|originalVolume)$/, "the sound"],
  [/^(voicePath|voiceVolume|voiceEffect|voiceStart)$/, "the voice-over"],
  [/^(filterId|effectId|beauty|hd)$/, "the look"],
  [/^captions?/, "captions"],
];

/** A plain name for a part of the edit ("the sound", "text: Hello"). */
export function labelOf(path: string, item?: unknown): string {
  const [key, id] = path.split("/");
  const found = LABELS.find(([re]) => re.test(key))?.[1] ?? "settings";
  if (!id) return found;
  const text = item && typeof item === "object" ? (item as Record<string, unknown>).text ?? (item as Record<string, unknown>).emoji : null;
  return typeof text === "string" && text ? `${found} "${text.slice(0, 40)}"` : found;
}

export type Conflict = { path: string; label: string; mine: unknown; theirs: unknown };

type Items = Map<string, Record<string, unknown>>;
const itemsOf = (v: unknown): Items => {
  const out: Items = new Map();
  if (Array.isArray(v)) for (const it of v) if (it && typeof it === "object" && typeof (it as { id?: unknown }).id === "string") out.set((it as { id: string }).id, it as Record<string, unknown>);
  return out;
};

/**
 * Three-way merge. [base] is the version both people started from, [mine]
 * the change being saved and [theirs] what was saved meanwhile. A part only
 * one side changed takes that side's change; a part both changed differently
 * is a conflict (the merged doc keeps theirs there until someone picks).
 */
export function mergeDocs(base: Doc, mine: Doc, theirs: Doc): { doc: Doc; conflicts: Conflict[] } {
  const doc: Doc = {};
  const conflicts: Conflict[] = [];
  const keys = new Set([...Object.keys(theirs), ...Object.keys(mine), ...Object.keys(base)]);
  for (const key of keys) {
    const b = base[key];
    const m = mine[key];
    const t = theirs[key];
    if (same(m, b)) {
      if (t !== undefined) doc[key] = t;
    } else if (same(t, b) || same(m, t)) {
      if (m !== undefined) doc[key] = m;
    } else if (ID_LISTS.has(key) && (Array.isArray(m) || m === undefined) && (Array.isArray(t) || t === undefined)) {
      const bi = itemsOf(b);
      const mi = itemsOf(m);
      const ti = itemsOf(t);
      const order = [...ti.keys(), ...[...mi.keys()].filter((id) => !ti.has(id) && !bi.has(id))];
      for (const id of bi.keys()) if (!order.includes(id) && mi.has(id) && !ti.has(id)) order.push(id);
      const list: Json[] = [];
      for (const id of order) {
        const ib = bi.get(id);
        const im = mi.get(id);
        const it = ti.get(id);
        let pick: unknown;
        if (same(im, ib)) pick = it;
        else if (same(it, ib) || same(im, it)) pick = im;
        else {
          conflicts.push({ path: `${key}/${id}`, label: labelOf(`${key}/${id}`, im ?? it ?? ib), mine: im ?? null, theirs: it ?? null });
          pick = it;
        }
        if (pick !== undefined) list.push(pick as Json);
      }
      doc[key] = list;
    } else {
      conflicts.push({ path: key, label: labelOf(key), mine: m ?? null, theirs: t ?? null });
      if (t !== undefined) doc[key] = t;
    }
  }
  return { doc, conflicts };
}

/** Settles every conflict one way: "mine" keeps the incoming change, "theirs" the saved one. */
export function settle(merged: Doc, conflicts: Conflict[], prefer: "mine" | "theirs"): Doc {
  const doc: Doc = JSON.parse(JSON.stringify(merged));
  for (const c of conflicts) {
    const value = (prefer === "mine" ? c.mine : c.theirs) as Json | null;
    const [key, id] = c.path.split("/");
    if (!id) {
      if (value === null) delete doc[key];
      else doc[key] = value;
      continue;
    }
    const list = Array.isArray(doc[key]) ? (doc[key] as Json[]) : [];
    const at = list.findIndex((it) => it && typeof it === "object" && (it as { id?: unknown }).id === id);
    if (value === null) {
      if (at >= 0) list.splice(at, 1);
    } else if (at >= 0) list[at] = value;
    else list.push(value);
    doc[key] = list;
  }
  return doc;
}

/** "Changed the clips and text", for the version history. */
export function summarize(before: Doc, after: Doc): string {
  const parts: string[] = [];
  for (const key of new Set([...Object.keys(before), ...Object.keys(after)])) {
    if (same(before[key], after[key])) continue;
    if (ID_LISTS.has(key)) {
      const b = itemsOf(before[key]);
      const a = itemsOf(after[key]);
      const added = [...a.keys()].filter((id) => !b.has(id)).length;
      const removed = [...b.keys()].filter((id) => !a.has(id)).length;
      const word = key === "texts" ? "text" : "sticker";
      if (added) parts.push(`added ${added} ${word}${added > 1 && word === "sticker" ? "s" : ""}`);
      if (removed) parts.push(`removed ${removed} ${word}${removed > 1 && word === "sticker" ? "s" : ""}`);
      if (!added && !removed) parts.push(`changed ${word === "text" ? "text" : "stickers"}`);
      continue;
    }
    const label = labelOf(key);
    if (!parts.includes(`changed ${label}`)) parts.push(`changed ${label}`);
  }
  if (!parts.length) return "No changes";
  const text = parts.length === 1 ? parts[0] : `${parts.slice(0, -1).join(", ")} and ${parts[parts.length - 1]}`;
  return text[0].toUpperCase() + text.slice(1);
}

/** Every file link in a doc (keys ending in "path"/"Path"). */
export function filesOf(v: unknown, out: string[] = [], key = ""): string[] {
  if (typeof v === "string") {
    if (/path$/i.test(key) && v) out.push(v);
  } else if (Array.isArray(v)) v.forEach((x) => filesOf(x, out, key));
  else if (v && typeof v === "object") for (const [k, x] of Object.entries(v)) filesOf(x, out, k);
  return out;
}

const cocreatePrefix = (userId: string) => `${r2PublicUrl(`cocreate/${userId}`)}/`;

/** Checks an incoming doc: a JSON object of a sane size whose files are all members' uploads. */
export function checkDoc(input: unknown, memberIds: string[]): Doc | string {
  if (!input || typeof input !== "object" || Array.isArray(input)) return "Send the edit as a JSON object.";
  const text = JSON.stringify(input);
  if (Buffer.byteLength(text) > MAX_DOC_BYTES) return "This edit is too big to share.";
  if (!isR2Enabled()) return "Shared projects need uploads switched on.";
  const prefixes = memberIds.map(cocreatePrefix);
  for (const f of filesOf(input)) {
    if (f.includes("..") || !prefixes.some((p) => f.startsWith(p))) {
      return "Upload each clip and sound to the project first.";
    }
  }
  return JSON.parse(text) as Doc;
}
