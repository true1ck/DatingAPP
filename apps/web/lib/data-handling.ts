/**
 * Where the data is and who handles it, as `get_public_config` reports it, for
 * the privacy policy, the notice and the deletion page. The app says the same,
 * so neither can name a host or a company the other doesn't.
 */

export type DataHandling = {
  /** As the host names them; empty until it does. */
  hosting: string;
  identity: string;
  photo: string;
  /** Whole sentences about everyone else the server is set up to use. */
  others: readonly string[];
  delete_days: number;
  inactive_months: number;
};

/** What the server says now, over what the site was built with. */
export function withNames<Env extends Readonly<Record<string, string | undefined>>>(
  env: Env,
  data: DataHandling | null,
) {
  return {
    ...env,
    LEGAL_HOSTING: data?.hosting || env.LEGAL_HOSTING,
    LEGAL_IDENTITY_PROVIDER: data?.identity || env.LEGAL_IDENTITY_PROVIDER,
    LEGAL_PHOTO_PROVIDER: data?.photo || env.LEGAL_PHOTO_PROVIDER,
  };
}

const count = (n: number, unit: string) => `${n} ${unit}${n === 1 ? "" : "s"}`;

/** How long after deleting; nothing is claimed when the settings can't be read. */
export const erasedAfter = (data: DataHandling | null): string =>
  data ? count(data.delete_days, "day") : "a waiting period";

export const unusedFor = (data: DataHandling | null): string =>
  data ? count(data.inactive_months, "month") : "a long time";

const OTHERS_UNREAD =
  "- Others: companies that send our messages and handle payments. Reload this page in a few minutes to see their names.";

/** Fills `{{who else}}`, `{{erased after}}` and `{{unused for}}` in a legal text. */
export function withDataHandling(markdown: string, data: DataHandling | null): string {
  const others = data ? data.others.map((line) => `- ${line}`).join("\n") : OTHERS_UNREAD;
  return markdown
    .replaceAll("{{who else}}", () => others)
    .replaceAll("{{erased after}}", erasedAfter(data))
    .replaceAll("{{unused for}}", unusedFor(data));
}
