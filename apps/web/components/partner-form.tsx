import { savePartner } from "@/app/(admin)/admin/partners/actions";
import { ActionForm } from "@/components/action-form";
import { button, input } from "@/components/button";
import { SubmitButton } from "@/components/submit-button";
import { partnerKinds } from "@/lib/admin/partners";
import type { AdminPartner } from "@/lib/rpc/partners";

const label = "mb-1 block text-xs font-medium text-ink2";
const help = "mt-1 text-xs text-ink2";

/** Adds a partner, or changes the one given. */
export function PartnerForm({
  partner,
  cities,
}: {
  partner?: AdminPartner;
  cities: { code: string; name: string }[];
}) {
  return (
    // A saved partner shows what the database now holds, not what was typed.
    <ActionForm
      key={JSON.stringify([partner?.name, partner?.kind, partner?.city_code, partner?.contact_email, partner?.share_bps, partner?.share_months])}
      action={savePartner}
      className="max-w-xl"
    >
      {partner ? <input type="hidden" name="id" value={partner.id} /> : null}
      <div>
        <label htmlFor="name" className={label}>
          Partner name
        </label>
        <input id="name" name="name" required maxLength={80} defaultValue={partner?.name} className={input} />
        <p className={help}>Members see this as the host of their events.</p>
      </div>
      <div className="grid gap-4 wide:grid-cols-2">
        <div>
          <label htmlFor="kind" className={label}>
            Kind
          </label>
          <select id="kind" name="kind" required defaultValue={partner?.kind ?? ""} className={input}>
            <option value="" disabled>
              Choose one
            </option>
            {partnerKinds.map((k) => (
              <option key={k.kind} value={k.kind}>
                {k.label}
              </option>
            ))}
          </select>
        </div>
        <div>
          <label htmlFor="city_code" className={label}>
            City
          </label>
          <select
            id="city_code"
            name="city_code"
            required
            defaultValue={partner?.city_code ?? ""}
            className={input}
          >
            <option value="" disabled>
              Choose one
            </option>
            {cities.map((city) => (
              <option key={city.code} value={city.code}>
                {city.name}
              </option>
            ))}
          </select>
        </div>
      </div>
      <div>
        <label htmlFor="contact_email" className={label}>
          Contact email
        </label>
        <input
          id="contact_email"
          name="contact_email"
          type="email"
          required
          autoComplete="off"
          defaultValue={partner?.contact_email}
          className={input}
        />
      </div>
      <div className="grid gap-4 wide:grid-cols-2">
        <div>
          <label htmlFor="share_percent" className={label}>
            Share of date passes (%)
          </label>
          <input
            id="share_percent"
            name="share_percent"
            inputMode="decimal"
            required
            defaultValue={(partner?.share_bps ?? 2500) / 100}
            className={input}
          />
        </div>
        <div>
          <label htmlFor="share_months" className={label}>
            For how many months
          </label>
          <input
            id="share_months"
            name="share_months"
            type="number"
            min={0}
            max={36}
            required
            defaultValue={partner?.share_months ?? 6}
            className={input}
          />
        </div>
      </div>
      <p className={help}>
        They earn this share of what members they bring pay for date passes, for this long after each
        member joins.
      </p>
      <SubmitButton className={button.primary}>{partner ? "Save changes" : "Add partner"}</SubmitButton>
    </ActionForm>
  );
}
