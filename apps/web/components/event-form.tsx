import { saveEvent } from "@/app/(partner)/partner/events/actions";
import { ActionForm } from "@/components/action-form";
import { button, input } from "@/components/button";
import { PhotoField } from "@/components/photo-field";
import { SubmitButton } from "@/components/submit-button";
import { draftOf, formValues, latestDay, today } from "@/lib/partner/events";
import type { PartnerEvent } from "@/lib/rpc/partners";

const label = "mb-1 block text-xs font-medium text-ink2";
const help = "mt-1 text-xs text-ink2";

/** A new event, or the one given while it can still be changed. */
export function EventForm({
  event,
  venues,
  photo,
  minAge,
}: {
  event?: PartnerEvent;
  venues: { id: string; name: string }[];
  /** The age people can join at: no event is for anyone younger. */
  minAge: number;
  /** The public address of the picture it has now. */
  photo?: string | null;
}) {
  const values = formValues(event);
  const shown = event ? draftOf(event) : undefined;
  const waiting = event?.status === "waiting_approval";
  const live = event?.status === "live";
  return (
    // A saved event shows what the database now holds, not what was typed.
    <ActionForm
      key={JSON.stringify([values, shown?.image_path, event?.status, event?.change?.status])}
      action={saveEvent}
      className="max-w-xl"
    >
      {event ? <input type="hidden" name="event_id" value={event.event_id} /> : null}

      <div>
        <label htmlFor="title" className={label}>
          Title
        </label>
        <input
          id="title"
          name="title"
          required
          minLength={3}
          maxLength={80}
          defaultValue={values.title}
          className={input}
        />
      </div>

      <div>
        <label htmlFor="description" className={label}>
          Description (optional)
        </label>
        <textarea
          id="description"
          name="description"
          rows={4}
          maxLength={2000}
          defaultValue={values.description}
          aria-describedby="description-help"
          className={input}
        />
        <p id="description-help" className={help}>
          What happens, where to meet, what to bring. No phone numbers, links or handles.
        </p>
      </div>

      <div className="grid gap-4 wide:grid-cols-[minmax(0,1.4fr)_minmax(0,1fr)_minmax(0,1fr)]">
        <div>
          <label htmlFor="date" className={label}>
            Date
          </label>
          <input
            id="date"
            name="date"
            type="date"
            required
            min={today()}
            max={latestDay()}
            defaultValue={values.date}
            className={input}
          />
        </div>
        <div>
          <label htmlFor="start" className={label}>
            Starts
          </label>
          <input id="start" name="start" type="time" required defaultValue={values.start} className={input} />
        </div>
        <div>
          <label htmlFor="end" className={label}>
            Ends
          </label>
          <input id="end" name="end" type="time" required defaultValue={values.end} className={input} />
        </div>
      </div>
      <p className={help}>Indian time. An end before the start means the next day.</p>

      <div>
        <label htmlFor="venue_id" className={label}>
          Café
        </label>
        <select
          id="venue_id"
          name="venue_id"
          defaultValue={venues.some((v) => v.id === values.venue_id) ? values.venue_id : ""}
          aria-describedby="venue-help"
          className={input}
        >
          <option value="">Not chosen yet</option>
          {venues.map((venue) => (
            <option key={venue.id} value={venue.id}>
              {venue.name}
            </option>
          ))}
        </select>
        <p id="venue-help" className={help}>
          {venues.length === 0
            ? "There are no cafés open in your city yet. Write to us (below) to add yours; you can save a draft meanwhile."
            : "Needed before you send it. Write to us (below) if your café is missing."}
        </p>
      </div>

      <div className="grid grid-cols-2 gap-4 wide:grid-cols-4">
        <div>
          <label htmlFor="capacity" className={label}>
            Places
          </label>
          <input
            id="capacity"
            name="capacity"
            type="number"
            required
            min={2}
            max={1000}
            defaultValue={values.capacity}
            className={input}
          />
        </div>
        <div>
          <label htmlFor="age_min" className={label}>
            Youngest age
          </label>
          <input
            id="age_min"
            name="age_min"
            type="number"
            min={minAge}
            max={99}
            placeholder="Any"
            defaultValue={values.age_min}
            className={input}
          />
        </div>
        <div>
          <label htmlFor="age_max" className={label}>
            Oldest age
          </label>
          <input
            id="age_max"
            name="age_max"
            type="number"
            min={minAge}
            max={99}
            placeholder="Any"
            defaultValue={values.age_max}
            className={input}
          />
        </div>
        <div>
          <label htmlFor="price" className={label}>
            Price at the door (₹)
          </label>
          <input id="price" name="price" inputMode="decimal" defaultValue={values.price} className={input} />
        </div>
      </div>

      <div>
        <label htmlFor="women_share" className={label}>
          Share of places for women (%)
        </label>
        <input
          id="women_share"
          name="women_share"
          inputMode="decimal"
          defaultValue={values.women_share}
          aria-describedby="share-help"
          className={`${input} max-w-40`}
        />
        <p id="share-help" className={help}>
          Until a day before the start, neither women nor men can take the places kept for the other;
          they wait instead. Leave it empty for no rule.
        </p>
      </div>

      {photo ? (
        <div>
          {/* eslint-disable-next-line @next/next/no-img-element -- a public picture, shown as it is stored */}
          <img src={photo} alt={`Picture of ${shown?.title}`} className="max-h-48 rounded-thumb bg-soft object-cover" />
          <label className="flex min-h-11 items-center gap-3 text-sm side:min-h-9">
            <input type="checkbox" name="remove_photo" className="size-5 shrink-0 accent-ink" />
            Remove this picture
          </label>
        </div>
      ) : null}
      <PhotoField
        name="photo"
        label={photo ? "New picture" : "Picture (optional)"}
        help="Members see it with the event."
      />

      {live ? (
        <p className="text-sm">
          This event is live. More places open at once. Any other change waits for our approval, and
          members see the event as it was until then.
          {event.change?.status === "waiting_approval"
            ? " Saving without sending takes your waiting change back."
            : ""}
        </p>
      ) : null}
      {waiting ? (
        <p className="text-sm">
          This event is waiting for approval. Saving it as a draft takes it back; sending it again
          puts your changes in front of us.
        </p>
      ) : null}
      <div className="flex flex-wrap gap-2">
        {/* First, so that pressing Enter in a field never sends it. */}
        <SubmitButton name="intent" value="draft" className={button.quiet}>
          {live ? "Save without sending" : "Save draft"}
        </SubmitButton>
        <SubmitButton name="intent" value="submit" className={button.primary}>
          {live ? "Save and send for approval" : "Send for approval"}
        </SubmitButton>
      </div>
    </ActionForm>
  );
}
