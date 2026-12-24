import { PrivatePhoto } from "@/components/private-photo";
import type { MiniProfile } from "@/lib/admin/matches";
import { intentWords } from "@/lib/admin/review";

/** A member as a reviewer compares them. */
export function ProfileCard({ member, url }: { member: MiniProfile; url?: string }) {
  return (
    <div className="min-w-0 space-y-3">
      <h3 className="font-serif text-[24px] leading-tight break-words">
        {member.first_name}, {member.age} · {member.gender} · {member.area ?? "no area"}
      </h3>
      <p className="text-sm">
        {[member.job_title, member.intent ? intentWords(member.intent) : null].filter(Boolean).join(" · ")}
      </p>
      {url ? (
        <div className="max-w-60">
          <PrivatePhoto src={url} alt={`Photo of ${member.first_name}`} />
        </div>
      ) : null}
      <dl className="space-y-2">
        {member.prompts.map((prompt) => (
          <div key={prompt.question}>
            <dt className="text-xs text-ink2">{prompt.question}</dt>
            <dd className="break-words">{prompt.answer}</dd>
          </div>
        ))}
      </dl>
    </div>
  );
}
