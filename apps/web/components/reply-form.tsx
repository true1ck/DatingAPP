import { replyToMessage } from "@/app/(admin)/admin/support/actions";
import { ActionForm } from "./action-form";
import { button, input } from "./button";
import { labelText } from "./staff-forms";
import { SubmitButton } from "./submit-button";

/** A reply to a support message, from the inbox or from the list of bans. */
export function ReplyForm({
  requestId,
  summary,
  fields,
  closed = false,
}: {
  requestId: string;
  summary: string;
  /** Their account is closed. */
  closed?: boolean;
  /** Where to come back to. */
  fields: Record<string, string>;
}) {
  const id = `reply-${requestId}`;
  return (
    <ActionForm action={replyToMessage} summary={summary}>
      <input type="hidden" name="request_id" value={requestId} />
      {Object.entries(fields).map(([name, value]) => (
        <input key={name} type="hidden" name={name} value={value} />
      ))}
      <p className="text-sm">
        They get it in the app, and by email too if they gave one. Don&apos;t ask for passwords,
        codes or ID numbers.
        {closed
          ? " Their account is closed: they can read it there only while still signed in, so email is the sure way."
          : ""}
      </p>
      <div>
        <label htmlFor={id} className={labelText}>
          Reply
        </label>
        <textarea
          id={id}
          name="text"
          required
          maxLength={2000}
          className={`${input} min-h-24 side:min-h-24`}
        />
      </div>
      <label className="flex min-h-11 items-center gap-2 text-sm">
        <input type="checkbox" name="close" value="yes" className="size-5 shrink-0" />
        Close the message after sending
      </label>
      <SubmitButton className={button.primary}>Send reply</SubmitButton>
    </ActionForm>
  );
}
