import { signedPhotoUrls } from "@/lib/admin/photos";
import { reviewError, type ReviewProfile } from "@/lib/admin/review";
import { requireStaff } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import { decideProfile } from "./actions";

export default async function ReviewPage({ searchParams }: PageProps<"/admin/review">) {
  await requireStaff();
  const { error: code } = await searchParams;
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_review_queue");
  if (error) return <p role="alert">{reviewError(error.message)}</p>;

  const profiles = data as unknown as ReviewProfile[];
  const urls = await signedPhotoUrls(profiles.flatMap((p) => p.photos.map((ph) => ph.path)));
  const message = reviewError(code);

  return (
    <main className="space-y-6">
      <h1 className="text-2xl font-semibold">Profile review ({profiles.length})</h1>
      {message ? <p role="alert">{message}</p> : null}
      {profiles.length === 0 ? <p>No profiles are waiting.</p> : null}
      {profiles.map((p) => (
        <article key={p.user_id} className="space-y-3 rounded border p-4">
          <h2 className="text-xl">
            {p.first_name}, {p.age} · {p.gender} · {p.area ?? p.city_code}
          </h2>
          <p>{[p.job_title, p.company, p.education].filter(Boolean).join(" · ")}</p>
          <p>
            Legal name initial {p.legal_initial ?? "?"} · check {p.verification?.status ?? "none"}
            {p.flags.length > 0 ? ` · Flags: ${p.flags.join(", ")}` : ""}
          </p>
          <ul className="flex flex-wrap gap-2">
            {p.photos.map((photo) => (
              <li key={photo.id}>
                {/* Not next/image: its server-side cache would keep private photos. */}
                {/* eslint-disable-next-line @next/next/no-img-element */}
                <img
                  src={urls.get(photo.path)}
                  alt={`Photo ${photo.position + 1} of ${p.first_name}`}
                  className="h-48 w-auto"
                />
                <span>{photo.moderation}</span>
              </li>
            ))}
          </ul>
          <dl>
            {p.prompts.map((prompt) => (
              <div key={prompt.id}>
                <dt className="font-semibold">{prompt.question}</dt>
                <dd>{prompt.answer}</dd>
              </div>
            ))}
          </dl>
          <form action={decideProfile} className="space-y-2">
            <input type="hidden" name="user_id" value={p.user_id} />
            <label className="block" htmlFor={`reason-${p.user_id}`}>
              What needs to change (the member sees this)
            </label>
            <textarea
              id={`reason-${p.user_id}`}
              name="reason"
              maxLength={500}
              className="w-full rounded border p-2"
            />
            <div className="flex gap-2">
              <button name="decision" value="approve" className="rounded border px-4 py-2">
                Approve
              </button>
              <button name="decision" value="request_changes" className="rounded border px-4 py-2">
                Request changes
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
