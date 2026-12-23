import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { join } from "node:path";

const root = fileURLToPath(new URL("..", import.meta.url));

test("colours come from the design tokens, never from the pages", () => {
  const found = ["app", "components"].flatMap((folder) =>
    readdirSync(join(root, folder), { recursive: true, encoding: "utf8" })
      .filter((name) => /\.(tsx?|css)$/.test(name))
      .flatMap((name) =>
        readFileSync(join(root, folder, name), "utf8")
          .split("\n")
          .flatMap((line, i) =>
            /#[0-9a-fA-F]{3,8}\b|\brgba?\(|\bhsla?\(/.test(line) ? [`${folder}/${name}:${i + 1}`] : [],
          ),
      ),
  );
  assert.deepEqual(found, []);
});
