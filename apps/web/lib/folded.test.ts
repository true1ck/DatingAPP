import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const read = (path: string) => readFileSync(new URL(`../${path}`, import.meta.url), "utf8");

test("what folds on a café's page looks like something to press, not like a heading", () => {
  const page = read("app/(admin)/admin/venues/[id]/page.tsx");
  const folded = page.match(/<details\b/g)!.length;
  assert.equal(page.match(/<summary\b/g), null);
  assert.equal(page.match(/<Summary\b/g)!.length, folded);
  // The arrow turns when its own <details> opens.
  assert.equal(page.match(/<details\b[^\n]*className="group\b/g)!.length, folded);
  assert.match(read("components/summary.tsx"), /underline underline-offset-4/);
});
