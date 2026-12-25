import { openEventNames } from "@/app/(admin)/admin/events/actions";
import { ActionForm } from "./action-form";
import { button } from "./button";
import { SubmitButton } from "./submit-button";

/**
 * The café isn't taking events that day (closed, or its partner is off): what
 * that means, and the way back. `waiting` is set where approving waits on it: for
 * a new event, or for a change that would move a live one there.
 */
export function VenueShut({ eventId, waiting }: { eventId: string; waiting?: "new" | "move" }) {
  return (
    <div className="max-w-prose space-y-2 border-y border-t-danger border-b-hairline py-3 text-sm">
      {waiting ? (
        <p>
          <strong>
            {waiting === "move"
              ? "The café isn't taking events on the day it would move to."
              : "The café isn't taking events that day."}
          </strong>{" "}
          It has closed the day, or its partner is switched off, so{" "}
          {waiting === "move" ? "the change" : "it"} can&apos;t be approved as it is. Ring the host:{" "}
          {waiting === "move" ? "refuse the change" : "send it back"}, or once the café agrees, say so
          here.
        </p>
      ) : (
        <p>
          <strong>The café isn&apos;t taking events that day.</strong> It has closed the day, or its
          partner is switched off. The event takes no new names and the host has been mailed. Ring
          the host: cancel it, or once the café agrees, let it take names again.
        </p>
      )}
      <ActionForm action={openEventNames}>
        <input type="hidden" name="event_id" value={eventId} />
        {waiting ? <input type="hidden" name="waiting" value="yes" /> : null}
        <SubmitButton className={button.quiet}>
          {waiting ? "The café agrees" : "Take names again"}
        </SubmitButton>
      </ActionForm>
    </div>
  );
}
