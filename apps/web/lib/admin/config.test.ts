import assert from "node:assert/strict";
import { test } from "node:test";
import { readdirSync, readFileSync } from "node:fs";
import {
  changeWords,
  flagName,
  groupSettings,
  hostManaged,
  hostNote,
  inputsFor,
  parseSetting,
  settingName,
  settingWarning,
  shareFrom,
  shownValue,
  specFor,
  type Json,
  travelWords,
} from "./config.ts";

/** What a form holding `value` would give back. */
function round(key: string, value: Json) {
  const inputs = inputsFor(specFor(key), value);
  return parseSetting(specFor(key), (name) => inputs[name] ?? []);
}
const typed = (key: string, inputs: Record<string, string[]>) =>
  parseSetting(specFor(key), (name) => inputs[name] ?? []);

test("a saved value survives the form unchanged", () => {
  const saved: [string, Json][] = [
    ["booking_window_hours", 72],
    ["payments_enabled", false],
    ["date_pass_price_paise", 39900],
    ["drop_weekday", 4],
    ["drop_time", "19:00"],
    ["verification_call_window", "10:00-20:00"],
    ["verification_mode", "manual"],
    ["safety_phone", null],
    ["support_email", ""],
    ["grievance_officer", { name: "", email: "" }],
    ["store_url", { ios: null, android: "https://play.google.com/x" }],
    ["weights", { values: 0.3, nice_to_haves: 0.2, lifestyle: 0.2, written: 0.2, taste: 0.1 }],
    ["date_pass_free_genders", ["woman", "nonbinary"]],
    ["note_review_terms", ["upi", "send money"]],
    ["a_new_setting", { x: 1 }],
  ];
  for (const [key, value] of saved) assert.deepEqual(round(key, value), { ok: true, value }, key);
});

test("values outside the rule are refused with the input to mark", () => {
  assert.equal(typed("booking_window_hours", { value: ["337"] }).ok, false);
  assert.equal(typed("booking_window_hours", { value: ["1.5"] }).ok, false);
  assert.equal(typed("date_pass_price_paise", { value: ["0.50"] }).ok, false);
  assert.deepEqual(typed("date_pass_price_paise", { value: ["₹399.5"] }), { ok: true, value: 39950 });
  assert.deepEqual(typed("verification_call_window", { from: ["20:00"], to: ["10:00"] }), {
    ok: false,
    error: "The first time must be the earlier.",
    field: "to",
  });
  assert.equal(
    typed("weights", { values: ["1"], nice_to_haves: ["1"], lifestyle: ["0"], written: ["0"], taste: ["0"] }).ok,
    false,
  );
  assert.equal(typed("matching_age_range", { min: ["40"], max: ["30"] }).ok, false);
  assert.equal(typed("photo_auto_moderation", { value: ["true"] }).ok, false);
});

test("values read as words", () => {
  assert.equal(shownValue("maintenance", true), "On");
  assert.equal(shownValue("date_pass_price_paise", 39900), "₹399");
  assert.equal(shownValue("drop_weekday", 4), "Thursday");
  assert.equal(shownValue("safety_phone", null), "Not set");
  assert.equal(
    shownValue("matching_age_range", { min: 21, max: 40 }),
    "Youngest: 21; Oldest: 40",
  );
});

test("the history says only what changed about a city", () => {
  const city = { is_open: true, weekly_matching_open: false, require_pair_review: true, max_male_share: 0.6 };
  const change = changeWords({
    at: "",
    by: null,
    action: "city_set",
    key: "blr",
    before: city,
    after: { ...city, max_male_share: 0.55 },
  });
  assert.deepEqual(change, { what: "City BLR", before: "most men 60%", after: "most men 55%" });
  assert.equal(shareFrom("55"), 0.55);
  assert.equal(shareFrom("101"), null);
});

test("what the host writes at every start can't be changed here", () => {
  const host = { onHost: true, supportEmail: "help@example.test", privacyEmail: "" };
  for (const key of ["site_url", "api_url", "staff_mfa_required", "support_email"]) {
    assert.ok(hostManaged(key, host), key);
  }
  assert.match(hostManaged("support_email", host)!, /mila config set SUPPORT_EMAIL/);
  // Contacts the host never gave stay the owner's.
  assert.equal(hostManaged("privacy_contact", host), null);
  assert.equal(hostManaged("grievance_officer", host), null);
  assert.equal(hostManaged("sms_daily_cap", host), null);
  assert.equal(hostManaged("verification_mode", host), null);
  assert.match(hostNote("verification_mode", host)!, /VERIFICATION_PROVIDER/);
  const named = { onHost: true, legalName: "Mila Social Private Limited", legalAddress: "1 Test Road" };
  assert.match(hostManaged("legal_entity_name", named)!, /mila config set LEGAL_ENTITY_NAME/);
  assert.match(hostManaged("legal_entity_address", named)!, /mila config set LEGAL_ENTITY_ADDRESS/);
  assert.equal(hostManaged("legal_entity_name", host), null);
});

test("selling the date pass with no seller for the receipt is said before it is saved", () => {
  const priced = { date_pass_price_paise: 39900, payments_keys_present: true };
  assert.match(settingWarning("payments_enabled", false, true, priced)!, /^Receipts have no business name or address/);
  assert.match(
    settingWarning("payments_enabled", false, true, { ...priced, legal_entity_name: "Mila", legal_entity_address: "" })!,
    /no business name or address/,
  );
  assert.match(
    settingWarning("payments_enabled", false, true, {
      ...priced, legal_entity_name: "Mila", legal_entity_address: "1 Test Road",
    })!,
    /^Members are asked to pay/,
  );
});

test("away from a host, every setting is the owner's", () => {
  const away = { onHost: false, supportEmail: "help@example.test" };
  for (const key of ["site_url", "api_url", "staff_mfa_required", "support_email"]) {
    assert.equal(hostManaged(key, away), null, key);
  }
  assert.equal(hostNote("verification_mode", away), null);
});

test("settings are grouped, found by their words and none is left out", () => {
  const all = ["gstin", "a_new_setting", "support_email", "site_url"].map((key) => ({
    key,
    description: key === "gstin" ? "Printed on receipts." : "",
  }));
  assert.deepEqual(
    groupSettings(all).map((g) => [g.title, g.settings.map((s) => s.key)]),
    [
      ["Needed before launch", ["site_url", "support_email"]],
      ["Money", ["gstin"]],
      ["Other", ["a_new_setting"]],
    ],
  );
  assert.deepEqual(groupSettings(all, "receipts").map((g) => g.title), ["Money"]);
  assert.deepEqual(groupSettings(all, "website")[0]?.settings.map((s) => s.key), ["site_url"]);
  assert.deepEqual(groupSettings(all, "nothing like this"), []);
  assert.equal(settingName("staff_mfa_required"), "Second sign-in step required for staff");
  assert.equal(settingName("sms_ip_hourly_cap"), "SMS IP hourly cap");
  assert.equal(flagName("pass_via_iap"), "Date pass through in-app purchase");
});

test("the seller printed on receipts is typed as text, under Money", () => {
  for (const key of ["legal_entity_name", "legal_entity_address"]) {
    assert.equal(specFor(key).kind, specFor("gstin").kind);
  }
  const rows = ["legal_entity_name", "legal_entity_address"].map((key) => ({
    key, description: "", value: "", editable: true,
  }));
  assert.deepEqual(groupSettings(rows, "").map((g) => g.title), ["Money"]);
});

test("a risky value says in plain words what it will do, before it is saved", () => {
  assert.match(settingWarning("emergency_number", "112", "911")!, /ring 911.*112/);
  assert.match(settingWarning("site_url", "https://a.in", "https://a.in:444")!, /links?/i);
  assert.match(settingWarning("api_url", null, "https://api.a.in")!, /pictures don't show/);
  assert.match(settingWarning("safety_phone", null, "9999999999")!, /somebody answers/);
  assert.match(settingWarning("safety_phone", "9999999999", null)!, /only the emergency number/);
  assert.match(settingWarning("maintenance", false, true)!, /maintenance screen/);
  assert.equal(settingWarning("maintenance", true, false), null);
  assert.match(settingWarning("sms_daily_cap", 500, 0)!, /No sign-in codes/);
  assert.equal(settingWarning("sms_daily_cap", 500, 900), null);
  assert.match(settingWarning("date_pass_price_paise", 39900, 0, { payments_enabled: true })!, /Dates become free/);
  assert.match(settingWarning("payments_enabled", true, false)!, /free.*waiting to be paid for are confirmed/);
  assert.match(settingWarning("min_join_age", 21, 25)!, /under 25 is refused/);
  assert.match(settingWarning("drop_time", "20:00", "18:00")!, /all follow this/);
  assert.match(settingWarning("max_intros_by_gender", {}, { woman: 2, man: 0, nonbinary: 2 })!, /^Men get no/);
  assert.equal(settingWarning("support_email", "", "a@b.in"), null);
});

test("what the privacy notice names is typed by staff only away from a host", () => {
  for (const key of ["legal_hosting", "legal_identity_provider", "legal_photo_provider"]) {
    assert.equal(hostManaged(key, { onHost: false }), null, key);
    assert.match(hostManaged(key, { onHost: true })!, /mila config set LEGAL_/, key);
    assert.match(settingWarning(key, "", "our own server")!, /asked to agree again/, key);
    assert.match(settingWarning(key, "our own server", "")!, /not been named/, key);
  }
  assert.equal(specFor("host_services").kind, "fixed");
  assert.equal(
    shownValue("host_services", { sms: "MSG91", tunnel: true, push: false, written_answers: true }),
    "MSG91, Cloudflare, OpenAI",
  );
  assert.equal(shownValue("host_services", { sms: "" }), "no text message service");
  assert.equal(shownValue("host_services", null), "Not set");
  assert.match(settingWarning("hard_delete_after_days", 30, 60)!, /asked to agree again/);
  assert.match(settingWarning("inactivity_erase_months", 12, 24)!, /asked to agree again/);
  assert.doesNotMatch(settingWarning("hard_delete_after_days", 30, 14)!, /asked to agree again/);
});

test("every setting the privacy notice speaks of warns before members are asked again", () => {
  // The settings data_handling() reads, from the migration that defines it.
  const folder = new URL("../../../../supabase/migrations/", import.meta.url);
  const newest = readdirSync(folder)
    .sort()
    .map((file) => readFileSync(new URL(file, folder), "utf8"))
    .filter((sql) => /function public\.data_handling\(\)/i.test(sql))
    .at(-1)!;
  const body = newest.split(/function public\.data_handling\(\)/i)[1]!.split("$$;")[0]!;
  const read = new Set([...body.matchAll(/public\.cfg\('([a-z_]+)'\)/g)].map((m) => m[1]!));
  read.add("consent_notice_version");

  // A change of each that says more than before.
  const saysMore: Record<string, [Json, Json]> = {
    chat_ai_screening: [false, true],
    consent_notice_version: ["v2", "v3"],
    hard_delete_after_days: [30, 60],
    inactivity_erase_months: [12, 24],
    legal_hosting: ["here", "there"],
    legal_identity_provider: ["", "someone"],
    legal_photo_provider: ["", "someone"],
    verification_mode: ["manual", "cashfree"],
  };
  read.delete("host_services"); // The server's own report: nobody types it.
  assert.deepEqual([...read].sort(), Object.keys(saysMore).sort());
  for (const [key, [before, after]] of Object.entries(saysMore)) {
    const warning = settingWarning(key, before, after, { host_services: { chat_model: true } });
    assert.match(warning ?? "", /asked to agree( to the notice)? again/, key);
    assert.match(warning ?? "", /told by push, or by text without push/, key);
    assert.match(warning ?? "", /no introductions, chats, dates or events/, key);
    assert.match(warning ?? "", /safety screens stay open/, key);
    assert.match(warning ?? "", /back does not undo it/, key);
  }
  // With no model on the server the notice names nobody new.
  assert.doesNotMatch(settingWarning("chat_ai_screening", false, true, {})!, /agree again/);
});

test("the join age can't be set under the age every page promises", () => {
  assert.equal(typed("min_join_age", { value: ["18"] }).ok, false);
  assert.equal(typed("min_join_age", { value: ["21"] }).ok, true);
});

test("travel times say where they came from, and that they are estimates", () => {
  assert.equal(
    travelWords({ last: null, pairs: { estimate: 6 } }, () => "then"),
    "All travel times are estimates. 6 are guesses from the straight line.",
  );
  const last = { at: "x", source: "ola" as const, saved: 4, missed: 0, failed: true };
  assert.equal(
    travelWords({ last, pairs: { ola: 4, staff: 2 } }, () => "Monday 1 April"),
    "All travel times are estimates. 4 are typical weekend drives from Ola Maps, last asked Monday 1 April. 2 were typed here and are left as they are. The last import failed.",
  );
});
