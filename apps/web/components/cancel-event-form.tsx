import { cancelEvent } from "@/app/(admin)/admin/events/actions";
import { ReasonForm } from "./staff-forms";

/** Staff taking a live event down. */
export function CancelEventForm({ eventId, reportId }: { eventId: string; reportId?: string }) {
  return (
    <ReasonForm
      id={`cancel-event-${eventId}`}
      summary="Cancel this event"
      effect="Everyone going or waiting is told it is off, and so is the host. It can't be undone."
      label="Why (the host reads this)"
      name="reason"
      maxLength={300}
      confirm="Cancel the event"
      danger
      fields={{ event_id: eventId, ...(reportId ? { report_id: reportId } : {}) }}
      action={cancelEvent}
    />
  );
}
