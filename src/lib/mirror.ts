// FLIQ MIRROR: a creator's explorable 3D space built from their public
// content. The space itself is drawn by the app from a reusable template;
// the server decides what goes in it and who may see each piece.

export const TEMPLATES = ["gallery", "studio", "garden", "orbit"] as const;
export const THEMES = ["violet", "ocean", "sunset", "forest", "gold", "mono"] as const;
export const ITEM_KINDS = ["video", "collection", "project", "community"] as const;
export type ItemKind = (typeof ITEM_KINDS)[number];
export type Item = { kind: ItemKind; id: string };

/** Most things one space holds; keeps it light on phones. */
export const MAX_ITEMS = 16;
/** What a space shows before its creator picks anything: their newest videos. */
export const DEFAULT_ITEMS = 8;

export function parseItems(raw: unknown): Item[] {
  if (!Array.isArray(raw)) return [];
  const out: Item[] = [];
  const seen = new Set<string>();
  for (const r of raw) {
    if (!r || typeof r !== "object") continue;
    const { kind, id } = r as { kind?: unknown; id?: unknown };
    if (typeof id !== "string" || !ITEM_KINDS.includes(kind as ItemKind)) continue;
    const key = `${kind}:${id}`;
    if (seen.has(key)) continue;
    seen.add(key);
    out.push({ kind: kind as ItemKind, id });
    if (out.length >= MAX_ITEMS) break;
  }
  return out;
}

/** Today as YYYY-MM-DD (UTC), for counting a visitor once a day. */
export const today = () => new Date().toISOString().slice(0, 10);
