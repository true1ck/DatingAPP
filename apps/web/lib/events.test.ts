import assert from "node:assert/strict";
import { test } from "node:test";
import { eventImageUrl, onPublicApi } from "./event-images.ts";
import { ageWords, balanceWords, eventWhen, priceWords } from "./events.ts";

test("says when an event is, in Indian time", () => {
  assert.equal(
    eventWhen("2027-01-02T13:00:00Z", "2027-01-02T16:00:00Z"),
    "Saturday 2 January, 6:30 PM to 9:30 PM",
  );
  // Past midnight in India, so the second day is named.
  assert.equal(
    eventWhen("2027-01-02T16:00:00Z", "2027-01-02T20:00:00Z"),
    "Saturday 2 January, 9:30 PM to Sunday 3 January, 1:30 AM",
  );
});

test("says who it is for and what it costs", () => {
  assert.equal(ageWords(24, 36), "24 to 36");
  assert.equal(ageWords(24, null), "24 and over");
  assert.equal(ageWords(null, 36), "Up to 36");
  assert.equal(ageWords(null, null), "Any age");
  assert.equal(balanceWords(0.5), "50% of places");
  assert.equal(balanceWords(null), "No balance rule");
  assert.equal(priceWords(0), "Free");
  assert.equal(priceWords(20000), "₹200, paid at the door");
});

test("puts a picture's address on the API address browsers use", () => {
  const stored = "event-id/picture.jpg";
  const url = eventImageUrl("https://api.example.com/", stored);
  assert.equal(url, `https://api.example.com/storage/v1/object/public/event-assets/${stored}`);
  assert.equal(
    onPublicApi("https://api.example.com", `http://kong:8000/storage/v1/object/public/event-assets/${stored}`),
    url,
  );
  assert.equal(onPublicApi("https://api.example.com", "https://elsewhere.example/x.jpg"), null);
});
