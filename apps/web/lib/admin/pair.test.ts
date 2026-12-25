import assert from "node:assert/strict";
import { test } from "node:test";
import { basics, interviewRows, mustsOf, preferenceWords, type FullProfile } from "./pair.ts";

const person: FullProfile = {
  id: "a",
  first_name: "Asha",
  gender: "woman",
  interested_in: ["man"],
  age: 28,
  area_id: null,
  area: "Indiranagar",
  intent: "serious",
  job_title: "Engineer",
  company: null,
  education: null,
  height_cm: 165,
  languages: ["English"],
  religion: null,
  diet: "non_veg",
  smoking: "never",
  drinking: null,
  has_children: false,
  wants_children: "open",
  photos: [],
  prompts: [],
  interview: [{ question: "Weekends?", answer: "Cafés" }],
  preferences: [
    { attribute: "age", importance: "must", value: { min: 27, max: 34 } },
    { attribute: "diet", importance: "nice", value: { any_of: ["veg", "non_veg"] } },
  ],
};

test("the two are lined up row by row", () => {
  const other: FullProfile = { ...person, first_name: "Ravi", height_cm: null, interview: [] };
  const rows = basics(person, other);
  assert.deepEqual(rows.find((r) => r.label === "Height"), {
    label: "Height",
    a: "165 cm",
    b: "Not said",
  });
  assert.equal(rows.find((r) => r.label === "Diet")!.a, "non veg");
  assert.deepEqual(interviewRows(person, other), [
    { label: "Weekends?", a: "Cafés", b: "Not answered" },
  ]);
});

test("what they ask of each other reads as words", () => {
  assert.deepEqual(mustsOf(person), ["Age: 27 to 34"]);
  assert.equal(preferenceWords(person.preferences[1]!), "Diet: veg, non veg");
  assert.equal(
    preferenceWords({ attribute: "children", importance: "must", value: { has_children: false, any_of: ["open"] } }),
    "Children: open; has no children",
  );
  assert.equal(
    preferenceWords({ attribute: "travel_minutes", importance: "must", value: { max: 45 } }),
    "Travel time: up to 45 minutes",
  );
});
