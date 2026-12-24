import assert from "node:assert/strict";
import { test } from "node:test";
import { inviteWords, normalizeCode, refusedCode, whenAndWhere } from "./codes.ts";

test("tidies a typed or linked code", () => {
  assert.equal(normalizeCode("abcd-1234"), "ABCD1234");
  assert.equal(normalizeCode(" run 28 "), "RUN28");
});

test("refuses anything that can't be a code", () => {
  for (const bad of ["", "abc", "a".repeat(21), "ABC<script>", "abc%20d", "क ख ग घ"]) {
    assert.equal(normalizeCode(bad), null, bad);
  }
});

test("says who invites and to what, naming no member", () => {
  const event = {
    title: "Sunday Run",
    startsAt: "2027-01-03T01:00:00Z",
    venue: "Third Wave",
    area: "Indiranagar",
  };
  assert.equal(whenAndWhere(event), "Sunday 3 January, 6:30 AM · Third Wave, Indiranagar");
  const at = { state: "valid", cityCode: "blr" } as const;
  const run = inviteWords({ ...at, kind: "event", host: "Kaapi Club", event });
  assert.equal(run.title, "Kaapi Club invites you to an event");
  assert.match(run.description, /^Sunday Run, Sunday 3 January.*dating app for people 21 and over/);
  assert.equal(
    inviteWords({ ...at, kind: "partner", host: "Kaapi Club" }).title,
    "Kaapi Club invites you to Mila",
  );
  assert.equal(inviteWords({ ...at, kind: "invite" }).title, "A Mila member invites you");
  for (const answer of [{ state: "invalid" }, { ...at, kind: "invite" }] as const) {
    assert.match(inviteWords(answer).description, /dating app/);
  }
});

test("a cancelled event's link says so, and other refusals stay alike", () => {
  const cancelled = refusedCode({
    message: "code_expired",
    cancelled_event: { title: "Sunrise Run", starts_at: "2027-01-02T01:00:00Z" },
  });
  assert.deepEqual(cancelled, {
    state: "cancelled",
    title: "Sunrise Run",
    startsAt: "2027-01-02T01:00:00Z",
  });
  assert.equal(inviteWords(cancelled).title, "This event was cancelled");
  for (const message of ["code_expired", "code_invalid", "code_used", "city_closed"]) {
    assert.deepEqual(refusedCode({ message }), { state: "invalid" });
  }
  assert.deepEqual(refusedCode({ message: "boom" }), { state: "unavailable" });
});
