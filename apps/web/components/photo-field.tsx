"use client";

import { useId, type ChangeEvent } from "react";
import { input } from "./button";

const LONGEST = 1600;

/**
 * Makes a phone's photo small enough to send and quick for members to load. If
 * that can't be done, or scripts don't run, the file goes as it is.
 */
async function shrink(field: HTMLInputElement) {
  const file = field.files?.[0];
  if (!file || file.size < 500_000) return;
  try {
    const picture = await createImageBitmap(file);
    const scale = Math.min(1, LONGEST / Math.max(picture.width, picture.height));
    const canvas = document.createElement("canvas");
    canvas.width = Math.round(picture.width * scale);
    canvas.height = Math.round(picture.height * scale);
    const draw = canvas.getContext("2d");
    if (!draw) return;
    // JPEG has no transparency: put the picture on white, not black.
    draw.fillStyle = "white";
    draw.fillRect(0, 0, canvas.width, canvas.height);
    draw.drawImage(picture, 0, 0, canvas.width, canvas.height);
    const small = await new Promise<Blob | null>((done) => canvas.toBlob(done, "image/jpeg", 0.85));
    if (!small || small.size >= file.size || field.files?.[0] !== file) return;
    const swap = new DataTransfer();
    swap.items.add(new File([small], "picture.jpg", { type: "image/jpeg" }));
    field.files = swap.files;
  } catch {
    // Not a picture this browser reads: the server says what is wrong with it.
  }
}

export function PhotoField({
  name,
  label,
  help = "Members see it with the date.",
}: {
  name: string;
  label: string;
  /** Who sees the picture, and where. */
  help?: string;
}) {
  const id = useId();
  return (
    <div>
      <label htmlFor={id} className="mb-1 block text-xs font-medium text-ink2">
        {label}
      </label>
      <input
        id={id}
        name={name}
        type="file"
        accept="image/jpeg,image/png,image/webp"
        aria-describedby={`${id}-help`}
        onChange={(event: ChangeEvent<HTMLInputElement>) => void shrink(event.currentTarget)}
        className={`${input} py-2 text-sm`}
      />
      <p id={`${id}-help`} className="mt-1 text-xs text-ink2">
        JPEG, PNG or WebP, up to 8 MB. {help}
      </p>
    </div>
  );
}
