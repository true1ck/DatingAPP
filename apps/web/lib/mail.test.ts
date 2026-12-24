import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const read = (path: string) => readFileSync(new URL(`../../../${path}`, import.meta.url), "utf8");

// Auth's default mail links to a code that only the browser that asked for it can
// trade in: opened on another device, the link is used up and nobody is signed in.
test("the sign-in mail links to the page that works on any device", () => {
  const mail = read("apps/web/public/mail/sign-in.html");
  assert.match(mail, /\/auth\/confirm\?token_hash=\{\{ \.TokenHash \}\}&type=magiclink"/);
  assert.doesNotMatch(mail, /ConfirmationURL/);
  // The page takes e-mail links only.
  assert.match(read("apps/web/app/(signin)/auth/confirm/actions.ts"), /const types = \["magiclink"\]/);
});

test("both stacks are told to use that mail", () => {
  assert.match(
    read("supabase/config.toml"),
    /^\[auth\.email\.template\.magic_link\]\nsubject = .+\ncontent_path = "\.\/apps\/web\/public\/mail\/sign-in\.html"$/m,
  );
  assert.match(
    read("deploy/compose.yml"),
    /GOTRUE_MAILER_TEMPLATES_MAGIC_LINK: http:\/\/web:3000\/mail\/sign-in\.html/,
  );
});
