import { openEventNames } from "@/app/(admin)/admin/events/actions";
import { ActionForm } from "./action-form";
import { button } from "./button";
import { SubmitButton } from "./submit-button";

/** A café closed the day this event is on: what that means, and the way back. */
export function VenueShut({ eventId }: { eventId: string }) {
  return (
    <div className="max-w-prose space-y-2 border-y border-t-danger border-b-hairline py-3 text-sm">
      <p>
        <strong>The café has closed that day.</strong> It takes no new names and the host has been
        mailed. Ring the host: cancel it, or once the café agrees, let it take names again.
      </p>
      <ActionForm action={openEventNames}>
        <input type="hidden" name="event_id" value={eventId} />
        <SubmitButton className={button.quiet}>Take names again</SubmitButton>
      </ActionForm>
    </div>
  );
}
