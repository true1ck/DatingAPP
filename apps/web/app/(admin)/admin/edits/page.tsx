import { signedPhotoUrls } from "@/lib/admin/photos";
import { reviewError, type ModerationItem } from "@/lib/admin/review";
import { requireStaff } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import { moderate } from "./actions";

export default async function EditsPage({ searchParams }: PageProps<"/admin/edits">) {
  await requireStaff();
  const { error: code } = await searchParams;
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_moderation_queue");
  if (error) return <p role="alert">{reviewError(error.message)}</p>;

  const items = data as unknown as ModerationItem[];
  const urls = await signedPhotoUrls(items.flatMap((i) => (i.photo_path ? [i.photo_path] : [])));
  const message = reviewError(code);

  return (
    <main className="space-y-6">
      <h1 className="text-2xl font-semibold">Edits and flags ({items.length})</h1>
      {message ? <p role="alert">{message}</p> : null}
      {items.length === 0 ? <p>Nothing is waiting.</p> : null}
      {items.map((item) => (
        <article key={item.queue_id} className="space-y-2 rounded border p-4">
          <h2 className="text-xl">
            {item.first_name} · {item.item_type} · {item.reason}
          </h2>
          {item.photo_path ? (
            // eslint-disable-next-line @next/next/no-img-element
            <img src={urls.get(item.photo_path)} alt="Edited profile" className="h-48 w-auto" />
          ) : null}
          {item.prompt_answer ? <p>{item.prompt_answer}</p> : null}
          {item.item_type === "profile" ? (
            <p>{[item.job_title, item.company, item.education].filter(Boolean).join(" · ")}</p>
          ) : null}
          <form action={moderate} className="space-y-2">
            <input type="hidden" name="queue_id" value={item.queue_id} />
            <label className="block" htmlFor={`reason-${item.queue_id}`}>
              Reason, if rejecting
            </label>
            <input
              id={`reason-${item.queue_id}`}
              name="reason"
              maxLength={500}
              className="w-full rounded border p-2"
            />
            <div className="flex gap-2">
              <button name="decision" value="approve" className="rounded border px-4 py-2">
                Approve
              </button>
              <button name="decision" value="reject" className="rounded border px-4 py-2">
                Reject
              </button>
            </div>
          </form>
        </article>
      ))}
    </main>
  );
}
