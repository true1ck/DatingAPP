import { ActionForm } from "@/components/action-form";
import { button, input } from "@/components/button";
import { PhotoField } from "@/components/photo-field";
import { SubmitButton } from "@/components/submit-button";
import { saveVenue } from "@/app/(admin)/admin/venues/actions";
import type { AdminVenue } from "@/lib/rpc/venues";

export type Area = { id: string; city_code: string; name: string };
export type CityName = { code: string; name: string };

const label = "mb-1 block text-xs font-medium text-ink2";
const help = "mt-1 text-xs text-ink2";
const check = "flex min-h-11 items-center gap-3 text-sm side:min-h-9";
const box = "size-5 shrink-0 accent-ink";

/** Adds a café, or changes the one given. */
export function VenueForm({
  venue,
  cities,
  areas,
  photo,
}: {
  venue?: AdminVenue;
  cities: CityName[];
  areas: Area[];
  /** The public address of the picture it has now. */
  photo?: string | null;
}) {
  const position = venue?.lat != null && venue.lng != null ? `${venue.lat}, ${venue.lng}` : "";
  return (
    // A saved café shows what the database now holds, not what was typed.
    <ActionForm key={JSON.stringify({ ...venue, free_slots_7d: 0 })} action={saveVenue} className="max-w-xl">
      {venue ? <input type="hidden" name="id" value={venue.id} /> : null}
      <input type="hidden" name="old_photo" value={venue?.photo_path ?? ""} />

      <div>
        <label htmlFor="name" className={label}>
          Café name
        </label>
        <input id="name" name="name" required maxLength={80} defaultValue={venue?.name} className={input} />
      </div>

      <div>
        <label htmlFor="area_id" className={label}>
          Area
        </label>
        <select id="area_id" name="area_id" required defaultValue={venue?.area_id ?? ""} className={input}>
          <option value="" disabled>
            Choose the area
          </option>
          {cities.map((city) => (
            <optgroup key={city.code} label={city.name}>
              {areas
                .filter((area) => area.city_code === city.code)
                .map((area) => (
                  <option key={area.id} value={area.id}>
                    {area.name}
                  </option>
                ))}
            </optgroup>
          ))}
        </select>
      </div>

      <div>
        <label htmlFor="address" className={label}>
          Street address
        </label>
        <textarea
          id="address"
          name="address"
          required
          rows={2}
          maxLength={300}
          defaultValue={venue?.address}
          className={input}
        />
      </div>

      <div>
        <label htmlFor="position" className={label}>
          Map position (optional)
        </label>
        <input
          id="position"
          name="position"
          inputMode="text"
          placeholder="12.9716, 77.5946"
          defaultValue={position}
          aria-describedby="position-help"
          className={input}
        />
        <p id="position-help" className={help}>
          In Google Maps, press and hold on the café (or right-click it) and copy the two numbers.
          Members get a map link from this.
        </p>
      </div>

      <div>
        <label htmlFor="first_date_menu" className={label}>
          First-date menu (optional)
        </label>
        <textarea
          id="first_date_menu"
          name="first_date_menu"
          rows={2}
          maxLength={500}
          defaultValue={venue?.first_date_menu ?? ""}
          aria-describedby="menu-help"
          className={input}
        />
        <p id="menu-help" className={help}>
          What two people can order, for example “Two coffees and a dessert, about ₹500”.
        </p>
      </div>

      {photo ? (
        <div>
          {/* eslint-disable-next-line @next/next/no-img-element -- a public picture, shown as it is stored */}
          <img src={photo} alt={`Picture of ${venue?.name}`} className="max-h-48 rounded-thumb bg-soft object-cover" />
          <label className={check}>
            <input type="checkbox" name="remove_photo" className={box} />
            Remove this picture
          </label>
        </div>
      ) : null}
      <PhotoField name="photo" label={photo ? "New picture" : "Picture (optional)"} />

      <label className={check}>
        <input type="checkbox" name="is_active" defaultChecked={venue?.is_active ?? true} className={box} />
        Open for dates
      </label>
      {venue ? (
        <p className={help}>
          Unticking stops its times being offered. Dates already booked here are not cancelled:
          cancel those times one by one if the café can&apos;t take them.
        </p>
      ) : (
        <label className={check}>
          <input type="checkbox" name="is_test" className={box} />
          Test café: only test accounts ever see it (this can&apos;t be changed later)
        </label>
      )}

      <SubmitButton className={button.primary}>{venue ? "Save changes" : "Add café"}</SubmitButton>
    </ActionForm>
  );
}
