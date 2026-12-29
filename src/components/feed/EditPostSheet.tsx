"use client";

import { useState } from "react";
import { Sheet } from "@/components/ui/Sheet";
import { Textarea } from "@/components/ui/Input";
import { Button } from "@/components/ui/Button";
import { Switch } from "@/components/ui/Switch";
import { toast } from "@/store/toast";
import { cn } from "@/lib/utils";
import type { VideoDTO } from "@/types/models";

const PRIVACY = [
  { id: "everyone", label: "Everyone" },
  { id: "followers", label: "Followers" },
  { id: "onlyMe", label: "Only me" },
];
const ALLOW = [
  { key: "allowComments", label: "Allow comments" },
  { key: "allowDuet", label: "Allow duet" },
  { key: "allowStitch", label: "Allow stitch" },
  { key: "allowDownload", label: "Allow downloads" },
] as const;

export type PostEdit = Pick<VideoDTO, "caption" | "privacy" | (typeof ALLOW)[number]["key"]>;

/** Changes a post that is already out: its caption, who can watch, and what others may do with it. */
export function EditPostSheet({ videoId, post, onClose, onSaved }: { videoId: string; post: PostEdit; onClose: () => void; onSaved: (post: PostEdit) => void }) {
  const [edit, setEdit] = useState<PostEdit>({
    caption: post.caption,
    privacy: post.privacy,
    allowComments: post.allowComments,
    allowDuet: post.allowDuet,
    allowStitch: post.allowStitch,
    allowDownload: post.allowDownload,
  });
  const [saving, setSaving] = useState(false);

  async function save() {
    setSaving(true);
    const res = await fetch(`/api/videos/${videoId}`, {
      method: "PATCH",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(edit),
    }).catch(() => null);
    const data = await res?.json().catch(() => null);
    setSaving(false);
    if (!res?.ok) return toast("error", data?.error || "Couldn't save. Try again.");
    toast("success", "Post updated");
    onSaved(edit);
    onClose();
  }

  return (
    <Sheet open onClose={onClose} title="Edit post" heightClass="max-h-[85vh]">
      <div className="px-4 py-4 flex flex-col gap-4">
        <Textarea value={edit.caption} onChange={(e) => setEdit({ ...edit, caption: e.target.value })} rows={4} maxLength={2200} aria-label="Caption" />
        <div>
          <p className="text-white text-sm font-semibold mb-2">Who can watch</p>
          <div className="flex gap-2">
            {PRIVACY.map((p) => (
              <button
                key={p.id}
                aria-pressed={edit.privacy === p.id}
                onClick={() => setEdit({ ...edit, privacy: p.id })}
                className={cn("px-3.5 py-1.5 rounded-full text-xs font-semibold border", edit.privacy === p.id ? "bg-white text-black border-white" : "border-border text-white")}
              >
                {p.label}
              </button>
            ))}
          </div>
        </div>
        {ALLOW.map((a) => (
          <div key={a.key} className="flex items-center justify-between">
            <span className="text-white text-sm">{a.label}</span>
            <Switch checked={edit[a.key]} onChange={(v) => setEdit({ ...edit, [a.key]: v })} label={a.label} />
          </div>
        ))}
        <Button fullWidth loading={saving} onClick={save}>
          Save
        </Button>
      </div>
    </Sheet>
  );
}
