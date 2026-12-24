import assert from "node:assert/strict";
import { test } from "node:test";
import {
  ageOn,
  callHours,
  indianDate,
  isBirthDate,
  isLate,
  readFail,
  readPass,
  underAge,
  verificationError,
  verificationNotice,
} from "./verification.ts";

const today = "2026-12-23";

const form = (values: Record<string, string>) => {
  const data = new FormData();
  for (const [name, value] of Object.entries(values)) data.set(name, value);
  return data;
};

const good = {
  dob: "1996-03-04",
  doc_kind: "aadhaar",
  doc_last4: "12ab",
  face_matches: "yes",
  legal_name: " Asha Rao ",
};

test("the day is the Indian one", () => {
  // 20:00 UTC is already tomorrow in India.
  assert.equal(indianDate(new Date("2026-12-23T20:00:00Z")), "2026-12-24");
  assert.equal(indianDate(new Date("2026-12-23T18:00:00Z")), "2026-12-23");
});

test("only real dates from 1900 to today are a date of birth", () => {
  assert.equal(isBirthDate("1996-02-29", today), true);
  assert.equal(isBirthDate(today, today), true);
  for (const bad of ["1997-02-29", "2026-12-24", "1899-12-31", "04/03/1996", "1996-13-01", ""]) {
    assert.equal(isBirthDate(bad, today), false, bad);
  }
});

test("turning 21 counts from the birthday, as the database counts it", () => {
  assert.equal(underAge("2005-12-23", today, 21), false);
  assert.equal(underAge("2005-12-24", today, 21), true);
  assert.equal(ageOn("2005-12-24", today), 20);
  assert.equal(ageOn("2005-12-23", today), 21);
  // Postgres: date '2024-02-29' - 21 years is 2003-02-28.
  assert.equal(underAge("2003-02-28", "2024-02-29", 21), false);
  assert.equal(underAge("2003-03-01", "2024-02-29", 21), true);
});

test("a pass sends the date of birth and the last four only", () => {
  assert.deepEqual(readPass(form(good), today, 21), {
    ok: true,
    args: {
      decision: "pass",
      dob: "1996-03-04",
      doc_kind: "aadhaar",
      doc_last4: "12AB",
      face_matches: true,
      legal_name: "Asha Rao",
    },
  });
});

test("a pass with something missing or too much is stopped before it is sent", () => {
  const code = (change: Record<string, string>) => {
    const read = readPass(form({ ...good, ...change }), today, 21);
    return read.ok ? "sent" : read.code;
  };
  assert.equal(code({ dob: "" }), "dob_required");
  assert.equal(code({ dob: "2027-01-01" }), "dob_required");
  assert.equal(code({ doc_kind: "ration_card" }), "doc_required");
  assert.equal(code({ doc_last4: "123456789012" }), "last4_only");
  assert.equal(code({ doc_last4: "12 4" }), "last4_only");
  assert.equal(code({ face_matches: "" }), "face_required");
});

test("under age needs its own tick, and then nothing else is sent", () => {
  const young = { ...good, dob: "2008-01-01" };
  assert.deepEqual(readPass(form(young), today, 21), {
    ok: false,
    code: "confirm_underage",
    field: "confirm_underage",
    age: 18,
  });
  assert.deepEqual(readPass(form({ ...young, confirm_underage: "yes" }), today, 21), {
    ok: true,
    args: { decision: "pass", dob: "2008-01-01" },
  });
  // Failing them with that date removes them too, so it asks just the same.
  assert.equal(readFail(form({ dob: "2008-01-01", reason: "Too young." }), today, 21).ok, false);
  assert.deepEqual(readFail(form({ dob: "2008-01-01", confirm_underage: "yes" }), today, 21), {
    ok: true,
    args: { decision: "fail", dob: "2008-01-01" },
  });
});

test("a fail needs a reason, and says when the face was the trouble", () => {
  const read = readFail(form({ reason: "no" }), today, 21);
  assert.equal(read.ok ? "sent" : read.code, "reason_required");
  assert.deepEqual(readFail(form({ reason: "Another person.", face_differs: "yes" }), today, 21), {
    ok: true,
    args: { decision: "fail", reason: "Another person.", face_matches: false },
  });
  assert.deepEqual(readFail(form({ reason: "ID unreadable.", dob: "1990-01-01" }), today, 21), {
    ok: true,
    args: { decision: "fail", reason: "ID unreadable.", dob: "1990-01-01" },
  });
});

test("late after two days, and only known codes become words", () => {
  const now = new Date("2026-12-23T12:00:00Z");
  assert.equal(isLate("2026-12-21T11:00:00Z", now), true);
  assert.equal(isLate("2026-12-21T13:00:00Z", now), false);
  assert.match(verificationError("confirm_underage", 19)!, /makes them 19/);
  assert.equal(verificationError("<b>"), "That didn't work. Try again.");
  assert.equal(verificationNotice("toString"), null);
  assert.match(verificationNotice("removed")!, /blocked/);
});

test("calling hours read as the app says them", () => {
  assert.equal(callHours("10:00-20:00"), "10 AM and 8 PM");
  assert.equal(callHours("09:30-18:00"), "9:30 AM and 6 PM");
});

test("the gender on the ID is sent only when it is one the profile can be compared with", () => {
  const data = (gender: string) => {
    const form = new FormData();
    for (const [name, value] of Object.entries({
      dob: "1995-05-05",
      doc_kind: "passport",
      doc_last4: "12ab",
      face_matches: "yes",
      doc_gender: gender,
    })) {
      form.set(name, value);
    }
    return form;
  };
  const args = (gender: string) => {
    const read = readPass(data(gender), "2026-12-24", 21);
    return read.ok ? read.args.doc_gender : "refused";
  };
  assert.equal(args("woman"), "woman");
  assert.equal(args("man"), "man");
  assert.equal(args(""), undefined);
  assert.equal(args("other"), undefined);
  assert.match(verificationError("already_claimed")!, /colleague is calling/);
});

test("a name never carries a number to the database", () => {
  assert.deepEqual(readPass(form({ ...good, legal_name: "Arvind 1234 5678 9012" }), today, 21), {
    ok: false,
    code: "name_digits",
    field: "legal_name",
  });
  assert.equal(readPass(form({ ...good, legal_name: "अरविंद १२३४" }), today, 21).ok, false);
  assert.match(verificationError("id_number")!, /last four/);
});
