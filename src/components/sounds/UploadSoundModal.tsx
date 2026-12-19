"use client";

import { useState } from "react";
import { Modal } from "@/components/ui/Modal";
import { Button } from "@/components/ui/Button";
import { Input, Label } from "@/components/ui/Input";

const MAX_SECONDS = 60;

export interface UploadedSound {
  id: string;
  title: string;
  artist: string;
  coverUrl: string;
  duration: number;
  isOriginal: boolean;
  videoCount: number;
}

/** How long an audio file plays, read by the browser. */
function audioSeconds(file: File): Promise<number> {
  return new Promise((resolve) => {
    const audio = document.createElement("audio");
    const url = URL.createObjectURL(file);
    audio.preload = "metadata";
    audio.onloadedmetadata = () => {
      URL.revokeObjectURL(url);
      resolve(Number.isFinite(audio.duration) ? Math.max(1, Math.round(audio.duration)) : 30);
    };
    audio.onerror = () => {
      URL.revokeObjectURL(url);
      resolve(30);
    };
    audio.src = url;
  });
}

/** Upload your own sound (a song you made, a voice clip...) for anyone to use. */
export function UploadSoundModal({
  open,
  onClose,
  onUploaded,
}: {
  open: boolean;
  onClose: () => void;
  onUploaded: (sound: UploadedSound) => void;
}) {
  const [file, setFile] = useState<File | null>(null);
  const [title, setTitle] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function submit() {
    if (!file) return setError("Choose a sound file");
    if (!title.trim()) return setError("Give your sound a name");
    setBusy(true);
    setError(null);
    try {
      const duration = Math.min(MAX_SECONDS, await audioSeconds(file));
      const contentType = file.type || "audio/mpeg";
      let res: Response;
      const slot = await fetch("/api/uploads/direct", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ kind: "sound", contentType }),
      });
      if (slot.ok) {
        const { uploadUrl, publicUrl } = await slot.json();
        const put = await fetch(uploadUrl, { method: "PUT", headers: { "Content-Type": contentType }, body: file });
        if (!put.ok) throw new Error("The upload didn't go through. Try again.");
        res = await fetch("/api/sounds", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ title: title.trim(), duration, audioUrl: publicUrl }),
        });
      } else if (slot.status === 404) {
        // Direct uploads are off: send the file through the website.
        const form = new FormData();
        form.set("file", file);
        form.set("title", title.trim());
        form.set("duration", String(duration));
        res = await fetch("/api/sounds", { method: "POST", body: form });
      } else {
        const d = await slot.json().catch(() => ({}));
        throw new Error(d.error || "Couldn't upload that sound");
      }
      const d = await res.json().catch(() => ({}));
      if (!res.ok) throw new Error(d.error || "Couldn't upload that sound");
      onUploaded(d.sound);
      setFile(null);
      setTitle("");
      onClose();
    } catch (e) {
      setError(e instanceof Error ? e.message : "Couldn't upload that sound");
    } finally {
      setBusy(false);
    }
  }

  return (
    <Modal open={open} onClose={busy ? () => {} : onClose}>
      <div className="p-5 flex flex-col gap-4">
        <h2 className="text-white text-lg font-bold">Upload a sound</h2>
        <p className="text-muted text-sm">
          Share a song or clip you own. Others can make videos with it. Only the first {MAX_SECONDS} seconds are used.
        </p>
        <div>
          <Label htmlFor="sound-file">Sound file</Label>
          <input
            id="sound-file"
            type="file"
            accept="audio/*"
            className="block w-full text-sm text-muted file:mr-3 file:rounded-lg file:border-0 file:bg-surface-2 file:px-3 file:py-2 file:text-white"
            onChange={(e) => {
              const f = e.target.files?.[0] ?? null;
              setFile(f);
              if (f && !title) setTitle(f.name.replace(/\.[^.]+$/, "").slice(0, 80));
            }}
          />
        </div>
        <div>
          <Label htmlFor="sound-title">Name</Label>
          <Input id="sound-title" value={title} maxLength={80} onChange={(e) => setTitle(e.target.value)} placeholder="My sound" />
        </div>
        {error && (
          <p className="text-danger text-sm" role="alert">
            {error}
          </p>
        )}
        <div className="flex gap-3 justify-end">
          <Button variant="secondary" onClick={onClose} disabled={busy}>
            Cancel
          </Button>
          <Button onClick={submit} loading={busy}>
            Upload
          </Button>
        </div>
      </div>
    </Modal>
  );
}
