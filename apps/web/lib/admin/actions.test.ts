// The proxy lets a staff page's actions run without a session (lib/paths.ts),
// so each one has to check who is asking.
import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { test } from "node:test";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("../../app/(admin)/admin", import.meta.url));
const files = readdirSync(root, { recursive: true, encoding: "utf8" }).filter((f) =>
  f.endsWith("actions.ts"),
);

/** Each top-level function, with everything up to the next one. */
function functions(source: string) {
  return source
    .split(/^(?=(?:export )?(?:async )?function )/m)
    .map((body) => ({ name: /function (\w+)/.exec(body)?.[1], body }))
    .filter((f) => f.name !== undefined);
}

test("every staff action checks the role before it does anything", () => {
  assert.ok(files.length > 10, "the actions are where this test looks");
  for (const file of files) {
    const all = functions(readFileSync(`${root}/${file}`, "utf8"));
    const checking = all.filter((f) => f.body.includes("await requireStaff(")).map((f) => f.name);
    for (const f of all.filter((f) => f.body.startsWith("export "))) {
      const checks = checking.some((name) =>
        name === f.name ? true : f.body.includes(`return ${name}(`),
      );
      assert.ok(checks, `${file}: ${f.name}`);
    }
  }
});
