"use client";

import { useState, useTransition } from "react";
import { Trash2 } from "lucide-react";
import { Button } from "@/components/ui/button";
import { deleteGig } from "./new/actions";

export function DeleteGigButton({ gigId }: { gigId: string }) {
  const [confirming, setConfirming] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [pending, startTransition] = useTransition();

  if (!confirming) {
    return (
      <Button
        size="sm"
        variant="outline"
        className="border-red-500/20 text-red-400 hover:bg-red-500/10"
        onClick={() => setConfirming(true)}
        aria-label="Delete gig"
      >
        <Trash2 className="h-3.5 w-3.5" />
      </Button>
    );
  }

  return (
    <div className="flex items-center gap-2">
      {error && <span className="text-xs text-red-400">{error}</span>}
      <Button
        size="sm"
        className="bg-red-500 text-white hover:bg-red-500/90"
        disabled={pending}
        onClick={() =>
          startTransition(async () => {
            const res = await deleteGig(gigId);
            if (res?.error) setError(res.error);
          })
        }
      >
        {pending ? "Deleting..." : "Delete"}
      </Button>
      <Button size="sm" variant="outline" disabled={pending} onClick={() => setConfirming(false)}>
        Cancel
      </Button>
    </div>
  );
}
