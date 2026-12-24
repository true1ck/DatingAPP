import type { Metadata } from "next";
import Link from "next/link";
import { ActionForm } from "@/components/action-form";
import { button, input, textLink } from "@/components/button";
import { Empty, ErrorNotice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { PrivatePhoto } from "@/components/private-photo";
import { SubmitButton } from "@/components/submit-button";
import { signedPhotoUrls } from "@/lib/admin/photos";
import {
  aboutTheMember,
  decisionEffect,
  EDIT_QUEUE_LIMIT,
  editError,
  flagWords,
  itemText,
  itemWords,
  strikeWords,
  type ContextMessage,
  type ModerationItem,
} from "@/lib/admin/review";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { formatDateTime, waitingFor, words } from "@/lib/format";
import { hasRole, memberLookupRoles, reviewerRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";
import { moderate } from "./actions";

export const metadata: Metadata = { title: "Edits and flags" };

/** The messages before the one being judged, so it can be judged fairly. */
function Context({
  sender,
  other,
  messages,
}: {
  sender: string;
  other: string;
  messages: ContextMessage[];
}) {
  return (
    <div className="max-w-prose">
      <p className="text-xs font-medium text-ink2">Before this message</p>
      <ol className="mt-1 space-y-2 border-l border-hairline pl-3 text-sm">
        {messages.map((message, i) => (
          <li key={i}>
            <p className="text-xs text-ink2">
              {message.from === "sender" ? sender : other} ·{" "}
              {formatDateTime(message.created_at)}
              {message.held ? " · not delivered" : ""}
            </p>
            <p className="break-words whitespace-pre-wrap">{message.body}</p>
          </li>
        ))}
      </ol>
    </div>
  );
}

export default async function EditsPage() {
  const viewer = await requireStaff(reviewerRoles);
  const opens = hasRole(viewer.roles, memberLookupRoles);
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_moderation_queue");
  if (error) return <ErrorNotice>{editError(rpcCode(error))}</ErrorNotice>;

  const items = data as unknown as ModerationItem[];
  const urls = await signedPhotoUrls([
    ...new Set(
      items.flatMap((i) => [
        ...(i.photo_path ? [i.photo_path] : []),
        ...(i.main_photo_path ? [i.main_photo_path] : []),
        ...(i.photos ?? []).map((p) => p.storage_path),
      ]),
    ),
  ]);
  const count = items.length >= EDIT_QUEUE_LIMIT ? `${items.length}+` : String(items.length);

  return (
    <div className="space-y-6">
      <PageHead context={`${count} waiting, oldest first`} title="Edits and flags" />
      {items.length === 0 ? <Empty>Nothing is waiting.</Empty> : null}

      <div className={items.length > 0 ? "border-t border-ink" : ""}>
        {items.map((item) => {
          const text = itemText(item);
          const photo = item.photo_path ? urls.get(item.photo_path) : undefined;
          // Nothing is approved unseen, except a flag with nothing to show.
          const visible = Boolean(photo ?? text) || aboutTheMember(item);
          const effect = decisionEffect(item);
          const strikes = strikeWords(item);
          const face = item.main_photo_path ? urls.get(item.main_photo_path) : undefined;
          const who = [item.first_name, item.age].filter(Boolean).join(", ");
          return (
            <article
              key={item.queue_id}
              className="flex flex-col gap-4 border-b border-hairline py-5 wide:flex-row"
            >
              {photo ? (
                <div className="w-full max-w-60 shrink-0">
                  <PrivatePhoto src={photo} alt={`Photo from ${item.first_name}`} />
                </div>
              ) : null}
              <div className="min-w-0 flex-1 space-y-3">
                <div className="flex items-start gap-3">
                  {face ? (
                    <div className="w-14 shrink-0">
                      <PrivatePhoto src={face} alt={`${item.first_name}'s first photo`} />
                    </div>
                  ) : null}
                  <div className="min-w-0">
                    <h2 className="font-serif text-[26px] leading-tight">
                      {who} · {itemWords(item.item_type)}
                    </h2>
                    <p className="text-xs text-ink2">
                      {flagWords(item.reason)} · waiting {waitingFor(item.created_at)}
                      {item.city_code ? ` · ${item.city_code.toUpperCase()}` : ""}
                      {item.other_first_name ? ` · to ${item.other_first_name}` : ""}
                    </p>
                    {opens ? (
                      <Link href={`/admin/members/${item.user_id}`} className={`${textLink} text-sm`}>
                        {item.first_name}&apos;s member page
                      </Link>
                    ) : null}
                  </div>
                </div>
                {item.message_context?.length ? (
                  <Context
                    sender={item.first_name}
                    other={item.other_first_name ?? "The other person"}
                    messages={item.message_context}
                  />
                ) : null}
                {text ? (
                  <p className="max-w-prose font-serif text-[22px] leading-snug break-words whitespace-pre-wrap">
                    {text}
                  </p>
                ) : null}
                {item.photos?.length ? (
                  <div className="grid max-w-2xl grid-cols-2 gap-3 wide:grid-cols-4">
                    {item.photos.map((p, i) => (
                      <figure key={p.photo_id}>
                        <PrivatePhoto
                          src={urls.get(p.storage_path)}
                          alt={`Photo ${i + 1} of ${item.first_name}`}
                        />
                        <figcaption className="text-xs text-ink2">{words(p.moderation)}</figcaption>
                      </figure>
                    ))}
                  </div>
                ) : null}
                {effect ? <p className="max-w-prose text-xs text-ink2">{effect}</p> : null}
                {strikes ? <p className="text-sm">{strikes}</p> : null}
                {visible ? null : (
                  <p className="text-sm text-danger">
                    This can&apos;t be shown here, so it can&apos;t be approved.
                  </p>
                )}
                <ActionForm action={moderate} className="max-w-xl space-y-2">
                  <input type="hidden" name="queue_id" value={item.queue_id} />
                  <div>
                    <label
                      htmlFor={`reason-${item.queue_id}`}
                      className="mb-1 block text-xs font-medium text-ink2"
                    >
                      Reason, if rejecting
                    </label>
                    <input
                      id={`reason-${item.queue_id}`}
                      name="reason"
                      maxLength={500}
                      className={input}
                    />
                  </div>
                  <div className="flex gap-2">
                    <SubmitButton
                      name="decision"
                      value="approve"
                      disabled={!visible}
                      className={button.quiet}
                    >
                      Approve
                    </SubmitButton>
                    <SubmitButton name="decision" value="reject" className={button.danger}>
                      Reject
                    </SubmitButton>
                  </div>
                </ActionForm>
              </div>
            </article>
          );
        })}
      </div>
    </div>
  );
}
