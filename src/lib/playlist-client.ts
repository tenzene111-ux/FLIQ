/** A playlist as lists show it. */
export interface PlaylistBrief {
  id: string;
  name: string;
  videoCount: number;
  coverUrl: string | null;
}

/** Calls /api/playlists from the browser. Exactly one of data and error is set. */
export async function playlistApi<T>(
  method: "GET" | "POST" | "PATCH" | "DELETE",
  path: string,
  body?: unknown
): Promise<{ data: T; error?: undefined } | { data?: undefined; error: string }> {
  const res = await fetch(`/api/playlists${path}`, {
    method,
    headers: body ? { "Content-Type": "application/json" } : undefined,
    body: body ? JSON.stringify(body) : undefined,
  }).catch(() => null);
  const data = await res?.json().catch(() => null);
  return res?.ok && data ? { data } : { error: data?.error || "Something went wrong. Try again." };
}
