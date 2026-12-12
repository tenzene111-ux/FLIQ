// Browser side of Phase 4 direct uploads: files go straight to Cloudflare
// (videos → Stream, pictures → R2) instead of through the website, which caps
// requests at ~4.5 MB on Vercel. Every helper returns null when the server
// says direct uploads are off, so callers can fall back to the old upload.

type Progress = (fraction: number) => void;

function send(method: string, url: string, body: XMLHttpRequestBodyInit, headers: Record<string, string>, onProgress?: Progress) {
  return new Promise<{ status: number; text: string }>((resolve, reject) => {
    const xhr = new XMLHttpRequest();
    xhr.open(method, url);
    for (const [k, v] of Object.entries(headers)) xhr.setRequestHeader(k, v);
    xhr.upload.onprogress = (e) => {
      if (e.lengthComputable) onProgress?.(e.loaded / e.total);
    };
    xhr.onload = () => resolve({ status: xhr.status, text: xhr.responseText });
    xhr.onerror = () => reject(new Error("Check your connection and try again."));
    xhr.send(body);
  });
}

async function askForUpload(body: object) {
  const res = await fetch("/api/uploads/direct", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
  if (res.status === 404) return null;
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(data.error || "Couldn't start the upload");
  return data;
}

/** Uploads a video to Cloudflare Stream; returns its Stream id, or null if direct uploads are off. */
export async function uploadVideoDirect(file: Blob, onProgress?: Progress): Promise<string | null> {
  const upload = (await askForUpload({ kind: "video" })) as { uploadUrl: string; uid: string } | null;
  if (!upload) return null;
  const form = new FormData();
  form.append("file", file, "video");
  const res = await send("POST", upload.uploadUrl, form, {}, onProgress);
  if (res.status < 200 || res.status >= 300) throw new Error("The video upload didn't go through. Try again.");
  return upload.uid;
}

/** Uploads pictures to R2; returns their public addresses in order, or null if direct uploads are off. */
export async function uploadPhotosDirect(files: File[], onProgress?: Progress): Promise<string[] | null> {
  const urls: string[] = new Array(files.length);
  const done = new Array(files.length).fill(0);
  const report = () => onProgress?.(done.reduce((a, b) => a + b, 0) / files.length);
  for (const type of [...new Set(files.map((f) => f.type))]) {
    const indexes = files.map((f, i) => (f.type === type ? i : -1)).filter((i) => i >= 0);
    const data = (await askForUpload({ kind: "image", contentType: type, count: indexes.length })) as {
      uploads: { uploadUrl: string; publicUrl: string }[];
    } | null;
    if (!data) return null;
    await Promise.all(
      indexes.map(async (fileIndex, n) => {
        const slot = data.uploads[n];
        const res = await send("PUT", slot.uploadUrl, files[fileIndex], { "Content-Type": type }, (f) => {
          done[fileIndex] = f;
          report();
        });
        if (res.status < 200 || res.status >= 300) throw new Error("A photo upload didn't go through. Try again.");
        urls[fileIndex] = slot.publicUrl;
      }),
    );
  }
  return urls;
}

/** Waits (up to ~3 minutes) while Cloudflare encodes a direct video upload; returns its final status. */
export async function waitForVideo(uid: string): Promise<string> {
  for (let i = 0; i < 60; i++) {
    const res = await fetch(`/api/uploads/video/${uid}`);
    const data = await res.json().catch(() => ({}));
    if (res.ok && data.status !== "processing") return data.status as string;
    await new Promise((r) => setTimeout(r, 3000));
  }
  return "processing";
}
