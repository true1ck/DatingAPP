// Shared by the end-to-end checks. They only ever run against the local stack:
// they create and delete users and read one-time codes from container logs.
import { execFileSync, spawnSync } from "node:child_process";

export function stackEnv() {
  const out = execFileSync("npx", ["supabase", "status", "-o", "env"], { encoding: "utf8" });
  const env = Object.fromEntries(
    [...out.matchAll(/^([A-Z0-9_]+)="?(.*?)"?$/gm)].map((m) => [m[1], m[2]]),
  );
  if (!/^http:\/\/(127\.0\.0\.1|localhost):/.test(env.API_URL ?? "")) {
    throw new Error("These checks only run against a local Supabase stack.");
  }
  return env;
}

export function psql(sql) {
  return execFileSync(
    "docker",
    ["exec", "-i", "supabase_db_mila", "psql", "-U", "postgres", "-At", "-v", "ON_ERROR_STOP=1"],
    { input: sql, encoding: "utf8" },
  ).trim();
}

/** The newest code the SMS hook logged for this number (SMS_DRY_RUN=true). */
export async function dryRunCode(phone) {
  const pattern = new RegExp(`\\[dry run\\] code for \\${phone}: (\\d{6})`, "g");
  for (let attempt = 0; attempt < 20; attempt++) {
    const logs = spawnSync("docker", ["logs", "--since", "2m", "supabase_edge_runtime_mila"], {
      encoding: "utf8",
    });
    const found = [...`${logs.stdout}${logs.stderr}`.matchAll(pattern)].at(-1);
    if (found) return found[1];
    await sleep(500);
  }
  throw new Error(`No dry-run code logged for ${phone}. Is SMS_DRY_RUN=true?`);
}

export const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

let failures = 0;
export function check(name, ok, got) {
  console.log(`${ok ? "ok  " : "FAIL"} ${name}${ok ? "" : ` -> ${JSON.stringify(got)}`}`);
  if (!ok) failures += 1;
}

export function finish() {
  if (failures) console.error(`${failures} check(s) failed`);
  process.exit(failures ? 1 : 0);
}
