import assert from "node:assert/strict";
import { test } from "node:test";
import {
  partnerFields,
  partnerInviteError,
  partnerProblems,
  partnerState,
  sharePercent,
  switchOffCafeWords,
} from "./partners.ts";

const form = (values: Record<string, string>) => {
  const data = new FormData();
  for (const [name, value] of Object.entries(values)) data.set(name, value);
  return data;
};

const good = {
  name: " Run Club ",
  kind: "run_club",
  city_code: "blr",
  contact_email: "host@example.test",
  share_percent: "12.5",
  share_months: "6",
};

test("turns the form into what admin_partner_save takes", () => {
  const { fields, wrong } = partnerFields(form(good));
  assert.deepEqual(wrong, []);
  assert.deepEqual(fields, {
    name: "Run Club",
    kind: "run_club",
    city_code: "blr",
    contact_email: "host@example.test",
    share_bps: 1250,
    share_months: 6,
  });
  assert.equal(sharePercent(fields.share_bps), "12.5%");
});

test("names each wrong field, against the input it came from", () => {
  const { wrong } = partnerFields(
    form({ ...good, name: "", kind: "club", contact_email: "x", share_percent: "51", share_months: "37" }),
  );
  assert.deepEqual(wrong, ["name", "kind", "contact_email", "share_bps", "share_months"]);
  const { problems, inputs } = partnerProblems(["share_bps", "share_bps", "made_up"]);
  assert.deepEqual(problems, ["Share: 0 to 50 percent.", "made_up"]);
  assert.deepEqual(inputs, ["share_percent", "made_up"]);
});

test("says what state a partner is in, worst first", () => {
  assert.equal(partnerState({ is_active: false, held: true, live: false }).label, "Switched off");
  assert.equal(partnerState({ is_active: true, held: true, live: false }).label, "Hidden by a report");
  assert.equal(partnerState({ is_active: true, held: false, live: true }).label, "Live");
  assert.equal(partnerState({ is_active: true, held: false, live: false }).label, "Not vetted");
});

test("explains a refused invitation", () => {
  assert.match(partnerInviteError("not_found")!, /switched off/);
  assert.match(partnerInviteError("other_partner")!, /another partner/);
});

test("switching a partner off says what becomes of its cafés", () => {
  const cafe = { id: "v", name: "Chai", is_active: true, booked_dates: 2 };
  assert.match(switchOffCafeWords([cafe])[0]!, /Chai is closed with them.*2 first dates booked there stay booked/);
  assert.deepEqual(switchOffCafeWords([{ ...cafe, is_active: false, booked_dates: 0 }]), []);
  assert.match(switchOffCafeWords([{ ...cafe, booked_dates: 1 }])[0]!, /1 first date booked there stays/);
  // Another host's event there is named, even at a café already closed.
  const hosted = [{ title: "Hill Walk", host: "Run Club", starts_at: "2027-01-02T05:30:00Z" }];
  const lines = switchOffCafeWords([{ ...cafe, is_active: false, booked_dates: 0, other_events: hosted }]);
  assert.equal(lines.length, 1);
  assert.match(lines[0]!, /“Hill Walk” by Run Club .*Chai: it takes no new names/);
  assert.equal(switchOffCafeWords([{ ...cafe, other_events: hosted }]).length, 2);
});
