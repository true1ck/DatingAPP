"use client";

import Link from "next/link";
import { startTransition, useActionState, type FormEvent } from "react";
import { searchMembers, type SearchState } from "@/app/(admin)/admin/members/actions";
import { cityName, type CityRow } from "@/lib/admin/cities";
import { stateWords } from "@/lib/admin/members";
import { Badge } from "./badge";
import { button, input, textLink } from "./button";
import { SubmitButton } from "./submit-button";

/** Looks members up. What is typed is posted, never put in the address. */
export function MemberSearch({ label, cities }: { label: string; cities: CityRow[] }) {
  const [state, send, pending] = useActionState<SearchState, FormData>(searchMembers, {});

  const submit = (event: FormEvent<HTMLFormElement>) => {
    // Sent this way, the box keeps what was typed.
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    startTransition(() => send(data));
  };

  return (
    <div className="space-y-4">
      <form action={send} onSubmit={submit} role="search" className="max-w-xl">
        <label htmlFor="q" className="mb-1 block text-xs font-medium text-ink2">
          {label}
        </label>
        <div className="flex gap-2">
          <input id="q" name="q" type="search" minLength={2} required autoComplete="off" className={input} />
          <SubmitButton className={button.primary}>Search</SubmitButton>
        </div>
        <p className="mt-1 text-xs text-ink2">
          A whole phone number, the start of a first name, or a member&apos;s id. Searches are recorded.
        </p>
      </form>

      {state.error ? (
        <p role="alert" className="text-sm text-danger">
          {state.error}
        </p>
      ) : null}

      <div aria-live="polite" aria-busy={pending || undefined}>
        {state.results ? (
          state.results.length === 0 ? (
            <p className="text-sm">
              No member matches. A phone number has to be typed in full; a name matches from its start.
            </p>
          ) : (
            <ul aria-label="Found" className="max-w-3xl border-t border-ink">
              {state.results.map((hit) => (
                <li key={hit.id} className="flex flex-wrap items-center gap-2 border-b border-hairline py-2">
                  <Link href={`/admin/members/${hit.id}`} className={`${textLink} inline-flex min-h-11 items-center side:min-h-9`}>
                    {[hit.first_name || "No name yet", hit.age].filter(Boolean).join(", ")}
                  </Link>
                  <span className="text-xs text-ink2">
                    {[cityName(cities, hit.city_code), stateWords(hit.state)].filter(Boolean).join(" · ")}
                  </span>
                  {hit.state === "banned" ? <Badge tone="urgent">Banned</Badge> : null}
                  {hit.suspended && hit.state !== "banned" ? <Badge tone="warn">Suspended</Badge> : null}
                  {hit.is_test ? <Badge>Test account</Badge> : null}
                </li>
              ))}
            </ul>
          )
        ) : null}
      </div>
    </div>
  );
}
