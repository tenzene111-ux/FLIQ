/**
 * Minimal WHIP (publish) / WHEP (play) client for Cloudflare Stream WebRTC.
 * Both are the same handshake: POST our SDP offer, get the SDP answer back,
 * keep the Location header to DELETE the session when done.
 */

function waitForIceGathering(pc: RTCPeerConnection, timeoutMs = 1500) {
  if (pc.iceGatheringState === "complete") return Promise.resolve();
  return new Promise<void>((resolve) => {
    const done = () => {
      pc.removeEventListener("icegatheringstatechange", check);
      clearTimeout(timer);
      resolve();
    };
    const check = () => pc.iceGatheringState === "complete" && done();
    const timer = setTimeout(done, timeoutMs);
    pc.addEventListener("icegatheringstatechange", check);
  });
}

async function negotiate(pc: RTCPeerConnection, endpoint: string) {
  const offer = await pc.createOffer();
  await pc.setLocalDescription(offer);
  // No trickle ICE: send the offer once with the candidates gathered so far.
  await waitForIceGathering(pc);
  const res = await fetch(endpoint, {
    method: "POST",
    headers: { "Content-Type": "application/sdp" },
    body: pc.localDescription?.sdp ?? offer.sdp,
  });
  if (!res.ok) throw new Error(`WebRTC handshake failed (${res.status})`);
  const answer = await res.text();
  await pc.setRemoteDescription({ type: "answer", sdp: answer });
  const location = res.headers.get("Location");
  return location ? new URL(location, endpoint).toString() : null;
}

export type RtcSession = { pc: RTCPeerConnection; close: () => void };

function session(pc: RTCPeerConnection, sessionUrl: string | null): RtcSession {
  return {
    pc,
    close: () => {
      pc.close();
      if (sessionUrl) fetch(sessionUrl, { method: "DELETE", keepalive: true }).catch(() => {});
    },
  };
}

const ICE_SERVERS: RTCIceServer[] = [{ urls: "stun:stun.cloudflare.com:3478" }];

export async function publishWhip(whipUrl: string, media: MediaStream): Promise<RtcSession> {
  const pc = new RTCPeerConnection({ iceServers: ICE_SERVERS, bundlePolicy: "max-bundle" });
  for (const track of media.getTracks()) pc.addTransceiver(track, { direction: "sendonly" });
  try {
    return session(pc, await negotiate(pc, whipUrl));
  } catch (err) {
    pc.close();
    throw err;
  }
}

export async function playWhep(whepUrl: string, onStream: (s: MediaStream) => void): Promise<RtcSession> {
  const pc = new RTCPeerConnection({ iceServers: ICE_SERVERS, bundlePolicy: "max-bundle" });
  pc.addTransceiver("video", { direction: "recvonly" });
  pc.addTransceiver("audio", { direction: "recvonly" });
  const stream = new MediaStream();
  pc.ontrack = (e) => {
    stream.addTrack(e.track);
    onStream(stream);
  };
  try {
    return session(pc, await negotiate(pc, whepUrl));
  } catch (err) {
    pc.close();
    throw err;
  }
}

/** Swaps camera/mic tracks in place (camera flip, reconnect) without renegotiating. */
export function replaceTracks(pc: RTCPeerConnection, media: MediaStream) {
  for (const t of pc.getTransceivers()) {
    const next = media.getTracks().find((track) => track.kind === t.receiver.track.kind);
    if (next && t.sender.track !== next) t.sender.replaceTrack(next).catch(() => {});
  }
}
