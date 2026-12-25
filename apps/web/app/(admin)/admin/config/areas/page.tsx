import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { ActionForm } from "@/components/action-form";
import { button, input, textLink } from "@/components/button";
import { ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { labelText } from "@/components/staff-forms";
import { SubmitButton } from "@/components/submit-button";
import {
  configError,
  configNotice,
  travelWords,
  type Area,
  type Travel,
  type TravelStatus,
} from "@/lib/admin/config";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { formatDate } from "@/lib/format";
import { ownerOnly } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";
import { saveArea, saveTravel } from "../actions";

export const metadata: Metadata = { title: "Areas and travel times" };

const heading = "border-b border-ink pb-1 font-serif text-[28px] leading-tight";

function AreaFields({ area, id }: { area?: Area; id: string }) {
  return (
    <div className="grid gap-3 wide:grid-cols-3">
      <div>
        <label htmlFor={`${id}-name`} className={labelText}>
          Name
        </label>
        <input
          id={`${id}-name`}
          name="name"
          required
          minLength={2}
          maxLength={60}
          defaultValue={area?.name}
          className={input}
        />
      </div>
      {(["lat", "lng"] as const).map((name) => (
        <div key={name}>
          <label htmlFor={`${id}-${name}`} className={labelText}>
            {name === "lat" ? "Latitude" : "Longitude"}
          </label>
          <input
            id={`${id}-${name}`}
            name={name}
            required
            inputMode="decimal"
            defaultValue={area?.[name]}
            className={input}
          />
        </div>
      ))}
    </div>
  );
}

export default async function AreasPage({ searchParams }: PageProps<"/admin/config/areas">) {
  await requireStaff(ownerOnly);
  const params = await searchParams;
  const code = typeof params.city === "string" ? params.city : "";
  if (!/^[a-z]{2,8}$/.test(code)) notFound();
  const supabase = await createClient();
  const [listed, city, imports] = await Promise.all([
    supabase.rpc("admin_areas", { city_code: code }),
    supabase.from("cities").select("name").eq("code", code).maybeSingle(),
    supabase.rpc("admin_travel_status", { city_code: code }),
  ]);
  if (listed.error) return <ErrorNotice>{configError(rpcCode(listed.error))}</ErrorNotice>;
  if (city.error) throw new Error(`cities failed: ${city.error.code}`);
  if (imports.error) throw new Error(`admin_travel_status failed: ${imports.error.code}`);
  if (!city.data) notFound();
  const { areas, travel } = listed.data as unknown as { areas: Area[]; travel: Travel[] };
  const from = areas.find((a) => a.area_id === params.from) ?? areas[0];
  const minutes = (to: string) =>
    travel.find((t) => t.from_area_id === from?.area_id && t.to_area_id === to)?.minutes;
  const notice = configNotice(params.done);

  return (
    <div className="space-y-8">
      <div className="space-y-3">
        <Link href="/admin/config" className={`${textLink} text-sm`}>
          Settings
        </Link>
        <PageHead context={city.data.name} title="Areas and travel times" />
      </div>
      {notice ? <Notice>{notice}</Notice> : null}

      <section aria-labelledby="areas" className="space-y-3">
        <h2 id="areas" className={heading}>
          Areas
        </h2>
        <p className="max-w-prose text-sm">
          Members choose the area they live in, and dates are offered at cafés that are a fair
          journey for both. The position is the middle of the area.
        </p>
        {areas.length === 0 ? (
          <p className="text-sm text-ink2">No areas yet.</p>
        ) : (
          <ul>
            {areas.map((area) => (
              <li key={area.area_id} className="border-b border-hairline py-3 text-sm">
                <p>
                  <span className="font-medium">{area.name}</span>{" "}
                  <span className="text-ink2">
                    {area.lat}, {area.lng} · {area.members} members · {area.venues} cafés
                  </span>
                </p>
                <div className="max-w-2xl [&>details]:border-b-0">
                  <ActionForm
                    key={`${area.name}-${area.lat}-${area.lng}`}
                    action={saveArea}
                    summary={`Change ${area.name}`}
                  >
                    <input type="hidden" name="city_code" value={code} />
                    <input type="hidden" name="area_id" value={area.area_id} />
                    <AreaFields area={area} id={area.area_id} />
                    <SubmitButton className={button.primary}>Save {area.name}</SubmitButton>
                  </ActionForm>
                </div>
              </li>
            ))}
          </ul>
        )}
        <div className="max-w-2xl">
          <ActionForm key={areas.length} action={saveArea} summary="Add an area">
            <input type="hidden" name="city_code" value={code} />
            <p className="text-sm">
              Travel times to the other areas are estimated from the distance. Check them below.
            </p>
            <AreaFields id="new" />
            <SubmitButton className={button.primary}>Add the area</SubmitButton>
          </ActionForm>
        </div>
      </section>

      {from ? (
        <section aria-labelledby="travel" className="space-y-3">
          <h2 id="travel" className={heading}>
            Travel times
          </h2>
          <p className="max-w-prose text-sm text-ink2">
            {travelWords(imports.data as unknown as TravelStatus, formatDate)}
          </p>
          <form method="get" className="flex flex-wrap items-end gap-3">
            <input type="hidden" name="city" value={code} />
            <div>
              <label htmlFor="from" className={labelText}>
                Starting from
              </label>
              <select id="from" name="from" defaultValue={from.area_id} className={input}>
                {areas.map((a) => (
                  <option key={a.area_id} value={a.area_id}>
                    {a.name}
                  </option>
                ))}
              </select>
            </div>
            <button type="submit" className={button.quiet}>
              Show
            </button>
          </form>
          <div className="max-w-xl">
            <ActionForm
              key={areas.map((a) => `${from.area_id}-${a.area_id}-${minutes(a.area_id)}`).join()}
              action={saveTravel}
            >
              <input type="hidden" name="city_code" value={code} />
              <input type="hidden" name="from" value={from.area_id} />
              <fieldset>
                <legend className="text-sm font-medium">Minutes from {from.name}</legend>
                <ul>
                  {areas.map((area) => (
                    <li
                      key={area.area_id}
                      className="flex items-center justify-between gap-3 border-b border-hairline py-2"
                    >
                      <label htmlFor={`to_${area.area_id}`} className="text-sm">
                        to {area.name}
                      </label>
                      <input
                        id={`to_${area.area_id}`}
                        name={`to_${area.area_id}`}
                        inputMode="numeric"
                        defaultValue={minutes(area.area_id)}
                        className={`${input} w-24`}
                      />
                    </li>
                  ))}
                </ul>
              </fieldset>
              <label className="flex min-h-11 items-center gap-2 text-sm">
                <input
                  type="checkbox"
                  name="both_ways"
                  value="yes"
                  defaultChecked
                  className="size-5 shrink-0"
                />
                The way back takes the same time
              </label>
              <SubmitButton className={button.primary}>Save the times</SubmitButton>
            </ActionForm>
          </div>
        </section>
      ) : null}
    </div>
  );
}
