// The legal texts in packages/copy are drafts with blanks, written [like this].
// Settings fill them when the site is built, and a production build refuses to
// finish while any is left (see next.config.ts).

/** Each blank and the setting that fills it. */
export const LEGAL_BLANKS = {
  "legal entity name": "LEGAL_ENTITY_NAME",
  "registered address": "LEGAL_ENTITY_ADDRESS",
  "court city": "LEGAL_COURT_CITY",
  "hosting provider and location": "LEGAL_HOSTING",
  "identity check provider": "LEGAL_IDENTITY_PROVIDER",
  "photo check provider": "LEGAL_PHOTO_PROVIDER",
  "grievance officer name": "GRIEVANCE_OFFICER_NAME",
  "grievance officer email": "GRIEVANCE_OFFICER_EMAIL",
  "privacy email": "PRIVACY_CONTACT_EMAIL",
  "support email": "SUPPORT_EMAIL",
} as const;

/** The files in packages/copy that pages publish. */
export const PUBLISHED_DOCUMENTS = [
  "consent-notice-v2.md",
  "privacy-policy.md",
  "terms.md",
  "safety.md",
  "child-safety.md",
  "community-rules.md",
  "refunds.md",
];

/** Everything the build fixes into the pages. */
export const LEGAL_SETTING_NAMES = [...Object.values(LEGAL_BLANKS), "LEGAL_APPROVED"];

type Env = Readonly<Record<string, string | undefined>>;

// "[text]" that isn't the start of a markdown link.
const BLANK = /\[([^\][]+)\](?![(\[])/g;

const settingFor = (blank: string): string | undefined =>
  Object.hasOwn(LEGAL_BLANKS, blank)
    ? LEGAL_BLANKS[blank as keyof typeof LEGAL_BLANKS]
    : undefined;

/** The text as published: notes to editors removed and known blanks filled. */
export function fillBlanks(markdown: string, env: Env): string {
  return markdown
    .replace(/<!--[\s\S]*?-->/g, "")
    .replace(BLANK, (whole, name: string) => {
      const setting = settingFor(name.replace(/\s+/g, " "));
      const value = setting ? env[setting]?.trim() : undefined;
      // A setting is plain text, never markup.
      return value ? value.replace(/[<>[\]]/g, "") : whole;
    })
    .trim();
}

export function blanksIn(markdown: string): string[] {
  return [...new Set([...markdown.matchAll(BLANK)].map((m) => m[1]!.replace(/\s+/g, " ")))];
}

/** What is still blank, with the setting that would fill it, per document. */
export function unfilled(env: Env, read: (file: string) => string): string[] {
  return PUBLISHED_DOCUMENTS.flatMap((file) =>
    blanksIn(fillBlanks(read(file), env)).map((blank) => {
      const setting = settingFor(blank);
      return `${file}: [${blank}]${setting ? ` (set ${setting})` : ""}`;
    }),
  );
}

/**
 * Stops a production build that would publish blanks. CI and local builds say
 * so explicitly with LEGAL_BLANKS=allow.
 */
export function assertNoBlanks(env: Env, read: (file: string) => string): void {
  if (env.LEGAL_BLANKS === "allow") return;
  const left = unfilled(env, read);
  if (left.length === 0) return;
  throw new Error(
    [
      "The legal texts still have blanks, so this build can't be published:",
      ...left.map((line) => `  ${line}`),
      "Fill the settings (apps/web/.env.example lists them) or edit packages/copy.",
      "Only for CI and local builds that nobody else will use: LEGAL_BLANKS=allow.",
    ].join("\n"),
  );
}
