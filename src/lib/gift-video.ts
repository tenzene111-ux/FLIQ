// Transparent gift videos for large and legendary gifts. MP4s can't carry
// transparency, so the file holds two pictures side by side: the gift itself
// (720 x 1280) on the left, and its transparency at half size at the top
// right. scripts/gift-video.mjs makes them; GiftVideo.tsx and the app's
// gift_video.dart play them.

export const GIFT_VIDEO = { width: 1080, height: 1280 } as const;
/** The longest a gift video may hold the screen, loading included. */
export const GIFT_VIDEO_LIMIT_MS = 20_000;

/** Whether a gift's animation is a transparent video rather than a Lottie file. Admin previews a new video from a blob: address. */
export function isGiftVideo(url: string | null | undefined): boolean {
  if (url?.startsWith("blob:")) return true;
  return Boolean(url && url.split(/[?#]/)[0].toLowerCase().endsWith(".mp4"));
}

/** The picture size of an MP4 file, or null if it isn't one with video in it. */
export function mp4Size(file: Buffer): { width: number; height: number } | null {
  if (file.length < 12 || file.toString("latin1", 4, 8) !== "ftyp") return null;
  const find = (start: number, end: number): { width: number; height: number } | null => {
    for (let at = start; at + 8 <= end; ) {
      let size = file.readUInt32BE(at);
      let head = 8;
      const type = file.toString("latin1", at + 4, at + 8);
      if (size === 1 && at + 16 <= end) {
        size = Number(file.readBigUInt64BE(at + 8));
        head = 16;
      } else if (size === 0) size = end - at;
      if (size < head || at + size > end) return null;
      if (type === "moov" || type === "trak") {
        const found = find(at + head, at + size);
        if (found) return found;
      } else if (type === "tkhd" && size >= head + 84) {
        // Width and height are the last two fields, 16.16 fixed point. Sound tracks have 0 x 0.
        const width = file.readUInt32BE(at + size - 8) / 65536;
        const height = file.readUInt32BE(at + size - 4) / 65536;
        if (width && height) return { width, height };
      }
      at += size;
    }
    return null;
  };
  return find(0, file.length);
}
