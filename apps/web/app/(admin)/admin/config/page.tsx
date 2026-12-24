import type { Metadata } from "next";
import Link from "next/link";
import { ActionForm } from "@/components/action-form";
import { Badge } from "@/components/badge";
import { button, input, textLink } from "@/components/button";
import { ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { labelText } from "@/components/staff-forms";
import { SubmitButton } from "@/components/submit-button";
import {
  changeWords,
  configError,
  configNotice,
  flagName,
  groupSettings,
  hostManaged,
  hostNote,
  settingName,
  shownValue,
  specFor,
  type AdminConfig,
  type City,
  type Flag,
} from "@/lib/admin/config";
import { hostFacts } from "@/lib/admin/host";
import { missingSettings } from "@/lib/admin/overview";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { formatDateTime } from "@/lib/format";
import { ownerOnly } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";
import { setCity, setFlag } from "./actions";

export const metadata: Metadata = { title: "Settings" };

const heading = "border-b border-ink pb-1 font-serif text-[28px] leading-tight";
const onOff = (value: boolean) => (value ? "On" : "Off");

function FlagRow({ name, rows, cities }: { name: string; rows: Flag[]; cities: City[] }) {
  const everywhere = rows.find((f) => f.city_code === null)!;
  const own = rows.filter((f) => f.city_code !== null);
  const cityName = (code: string | null) => cities.find((c) => c.code === code)?.name ?? code;
  const id = `flag-${name}`;
  return (
    <li aria-labelledby={id} className="border-b border-hairline py-3 text-sm">
      <p className="flex flex-wrap items-center gap-2">
        <span id={id} className="font-medium">
          {flagName(name)}
        </span>
        {everywhere.supported ? (
          <Badge tone={everywhere.enabled ? "strong" : "quiet"}>
            {onOff(everywhere.enabled)} everywhere
          </Badge>
        ) : (
          <Badge>Not built yet: can&apos;t be switched</Badge>
        )}
        {own.map((f) => (
          <Badge key={f.city_code} tone="warn">
            {cityName(f.city_code)}: {onOff(f.enabled)}
          </Badge>
        ))}
      </p>
      {everywhere.supported ? (
        <div className="max-w-xl [&>details]:border-b-0">
          <ActionForm action={setFlag} summary={`Switch ${flagName(name).toLowerCase()}`}>
            <input type="hidden" name="key" value={name} />
            <div className="flex flex-wrap gap-3">
              <div>
                <label htmlFor={`${id}-city`} className={labelText}>
                  Where
                </label>
                <select id={`${id}-city`} name="city" defaultValue="" className={input}>
                  <option value="">Everywhere</option>
                  {cities.map((c) => (
                    <option key={c.code} value={c.code}>
                      {c.name} only
                    </option>
                  ))}
                </select>
              </div>
              <div>
                <label htmlFor={`${id}-to`} className={labelText}>
                  Switch
                </label>
                <select
                  id={`${id}-to`}
                  name="enabled"
                  defaultValue={everywhere.enabled ? "off" : "on"}
                  className={input}
                >
                  <option value="on">On</option>
                  <option value="off">Off</option>
                  <option value="default">The same as everywhere (one city)</option>
                </select>
              </div>
            </div>
            <SubmitButton className={button.primary}>Save the switch</SubmitButton>
          </ActionForm>
        </div>
      ) : null}
    </li>
  );
}

const switches = [
  ["is_open", "Open to members", "People there can join."],
  ["weekly_matching_open", "Weekly introductions", "Needs the city open."],
  ["require_pair_review", "Review every pair", "Staff approve each introduction before it goes."],
] as const;

function CityRow({ city }: { city: City }) {
  const id = `city-${city.code}`;
  const share = Math.round(city.max_male_share * 1000) / 10;
  return (
    <li aria-labelledby={id} className="border-b border-hairline py-3 text-sm">
      <p className="flex flex-wrap items-center gap-2">
        <span id={id} className="font-medium">
          {city.name}
        </span>
        <Badge tone={city.is_open ? "strong" : "quiet"}>{city.is_open ? "Open" : "Closed"}</Badge>
        {city.weekly_matching_open ? <Badge tone="strong">Weekly introductions</Badge> : null}
        {city.require_pair_review ? <Badge>Pairs reviewed</Badge> : null}
        <span className="text-ink2">at most {share}% men</span>
        <Link
          href={`/admin/config/areas?city=${city.code}`}
          className={`${textLink} inline-block py-1`}
          aria-describedby={id}
        >
          Areas and travel times
        </Link>
      </p>
      <div className="max-w-xl [&>details]:border-b-0">
        <ActionForm
          key={[city.is_open, city.weekly_matching_open, city.require_pair_review, share].join()}
          action={setCity}
          summary={`Change ${city.name}`}
        >
          <input type="hidden" name="city_code" value={city.code} />
          <div>
            {switches.map(([name, label, note]) => (
              <label key={name} className="flex min-h-11 items-center gap-2 py-1">
                <input
                  type="checkbox"
                  name={name}
                  value="yes"
                  defaultChecked={city[name]}
                  className="size-5 shrink-0"
                />
                <span>
                  {label}
                  <span className="block text-xs text-ink2">{note}</span>
                </span>
              </label>
            ))}
          </div>
          <div>
            <label htmlFor={`${id}-share`} className={labelText}>
              Most men among members, percent
            </label>
            <input
              id={`${id}-share`}
              name="max_male_share"
              inputMode="decimal"
              required
              defaultValue={share}
              className={`${input} max-w-40`}
            />
          </div>
          <SubmitButton className={button.primary}>Save {city.name}</SubmitButton>
        </ActionForm>
      </div>
    </li>
  );
}

export default async function ConfigPage({ searchParams }: PageProps<"/admin/config">) {
  await requireStaff(ownerOnly);
  const { done, q } = await searchParams;
  const query = typeof q === "string" ? q : "";
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_config");
  if (error) return <ErrorNotice>{configError(rpcCode(error))}</ErrorNotice>;
  const { config, flags, cities, history } = data as unknown as AdminConfig;
  const notice = configNotice(done);
  const flagKeys = [...new Set(flags.map((f) => f.key))];
  const host = hostFacts();
  const missing = new Set(missingSettings(config).map((s) => s.key));
  const grouped = groupSettings(config, query);

  return (
    <div className="space-y-8">
      <PageHead context="Running the service without a database console" title="Settings" />
      {notice ? <Notice>{notice}</Notice> : null}

      <section aria-labelledby="cities" className="space-y-3">
        <h2 id="cities" className={heading}>
          Cities
        </h2>
        <ul>
          {cities.map((city) => (
            <CityRow key={city.code} city={city} />
          ))}
        </ul>
      </section>

      <section aria-labelledby="switches" className="space-y-3">
        <h2 id="switches" className={heading}>
          Switches
        </h2>
        <ul>
          {flagKeys.map((key) => (
            <FlagRow key={key} name={key} rows={flags.filter((f) => f.key === key)} cities={cities} />
          ))}
        </ul>
      </section>

      <section aria-labelledby="values" className="space-y-4">
        <h2 id="values" className={heading}>
          Values
        </h2>
        <form action="/admin/config" role="search" className="flex max-w-xl items-end gap-2">
          <div className="min-w-0 flex-1">
            <label htmlFor="q" className={labelText}>
              Find a setting
            </label>
            <input key={query} id="q" name="q" type="search" defaultValue={query} className={input} />
          </div>
          <button type="submit" className={button.quiet}>
            Find
          </button>
        </form>
        {grouped.length === 0 ? (
          <p className="text-sm">
            No setting matches.{" "}
            <Link href="/admin/config" className={textLink}>
              Show all
            </Link>
          </p>
        ) : null}
        {grouped.map((group) => (
          <div key={group.title} className="space-y-2">
            <h3 className="font-serif text-[22px] leading-tight">{group.title}</h3>
            <table className="table text-sm">
              <thead>
                <tr>
                  <th scope="col">Setting</th>
                  <th scope="col">Saved now</th>
                  <th scope="col">Change</th>
                </tr>
              </thead>
              <tbody>
            {group.settings.map((setting) => {
              const managed = hostManaged(setting.key, host);
              const note = managed ? `Managed on the host. ${managed}` : hostNote(setting.key, host);
              return (
                <tr key={setting.key}>
                  <td data-label="Setting" className="max-w-sm">
                    <span>
                      <span className="block font-medium">
                        {settingName(setting.key)}{" "}
                        {missing.has(setting.key) ? <Badge tone="urgent">Not set</Badge> : null}
                      </span>
                      <span className="block text-xs text-ink2">{setting.description}</span>
                      {note ? <span className="mt-1 block text-xs break-words">{note}</span> : null}
                    </span>
                  </td>
                  <td data-label="Saved now" className="max-w-xs break-words">
                    {shownValue(setting.key, setting.value)}
                  </td>
                  <td data-label="Change">
                    {managed ? (
                      <span className="text-ink2">Set on the host</span>
                    ) : specFor(setting.key).kind === "fixed" || !setting.editable ? (
                      <span className="text-ink2">Not from here</span>
                    ) : (
                      <Link
                        href={`/admin/config/${setting.key}`}
                        className={textLink}
                        aria-label={`Change ${settingName(setting.key)}`}
                      >
                        Change
                      </Link>
                    )}
                  </td>
                </tr>
              );
            })}
              </tbody>
            </table>
          </div>
        ))}
      </section>

      <section aria-labelledby="history" className="space-y-3">
        <h2 id="history" className={heading}>
          What was changed
        </h2>
        {history.length === 0 ? (
          <p className="text-sm text-ink2">Nothing has been changed yet.</p>
        ) : (
          <table className="table text-sm">
            <thead>
              <tr>
                <th scope="col">When</th>
                <th scope="col">What</th>
                <th scope="col">Before</th>
                <th scope="col">After</th>
                <th scope="col">By</th>
              </tr>
            </thead>
            <tbody>
              {history.map((change) => {
                const words = changeWords(change);
                return (
                  <tr key={`${change.at}-${change.action}-${change.key}`}>
                    <td data-label="When">{formatDateTime(change.at)}</td>
                    <td data-label="What">{words.what}</td>
                    <td data-label="Before" className="max-w-xs break-words">
                      {words.before}
                    </td>
                    <td data-label="After" className="max-w-xs break-words">
                      {words.after}
                    </td>
                    <td data-label="By" className="break-all">
                      {change.by ?? "The system"}
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        )}
      </section>
    </div>
  );
}
