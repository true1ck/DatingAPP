// Known vulnerabilities in what `npm audit` doesn't read: the app's Dart
// packages (pubspec.lock, against pub.dev's advisories) and the server
// functions' npm packages (deno.lock, against npm's). Only package names and
// versions are sent. The functions' jsr packages have no advisory database.
//
//   node scripts/deps/audit.mjs      exits 1 when something known is found
import { readFileSync } from "node:fs";
import { fileURLToPath, pathToFileURL } from "node:url";

/** Advisories looked at and accepted, each with why: id -> reason. */
const ACCEPTED = {};

/** The hosted packages of a pubspec.lock: [name, version]. */
export function pubPackages(lock) {
  const found = [];
  let name = null;
  let hosted = false;
  for (const line of lock.split("\n")) {
    const start = /^  ([a-z0-9_]+):\s*$/.exec(line);
    if (start) [name, hosted] = [start[1], false];
    else if (/^    source: hosted\s*$/.test(line)) hosted = true;
    else {
      const version = /^    version: "([^"]+)"/.exec(line);
      if (version && name && hosted) found.push([name, version[1]]);
    }
  }
  return found;
}

/** The npm packages of a deno.lock, as npm's bulk question takes them. */
export function denoPackages(lock) {
  const wanted = {};
  for (const key of Object.keys(JSON.parse(lock).npm ?? {})) {
    const match = /^(@?[^@]+)@([^_]+)/.exec(key);
    if (match) (wanted[match[1]] ??= []).push(match[2]);
  }
  return wanted;
}

/** Semantic version order, enough for advisory ranges; a pre-release comes first. */
export function compare(a, b) {
  const split = (v) => {
    const [core, pre] = v.split("+")[0].split(/-(.*)/s);
    return [core.split(".").map(Number), pre];
  };
  const [[x, preX], [y, preY]] = [split(a), split(b)];
  for (let i = 0; i < 3; i++) if ((x[i] ?? 0) !== (y[i] ?? 0)) return (x[i] ?? 0) - (y[i] ?? 0);
  if (preX === preY) return 0;
  if (preX === undefined) return 1;
  if (preY === undefined) return -1;
  return preX < preY ? -1 : 1;
}

/** Whether an advisory (OSV shape) covers a version of a package. */
export function affects(advisory, name, version) {
  if (advisory.withdrawn) return false;
  return (advisory.affected ?? []).some((entry) => {
    if (entry.package?.name !== name) return false;
    if (entry.versions?.length) return entry.versions.includes(version);
    return (entry.ranges ?? []).some((range) => {
      let inside = false;
      for (const event of range.events ?? []) {
        if (event.introduced && compare(version, event.introduced === "0" ? "0.0.0" : event.introduced) >= 0) inside = true;
        if (event.fixed && compare(version, event.fixed) >= 0) inside = false;
        if (event.last_affected && compare(version, event.last_affected) > 0) inside = false;
      }
      return inside;
    });
  });
}

async function get(url, options) {
  for (let attempt = 1; ; attempt++) {
    const response = await fetch(url, { ...options, signal: AbortSignal.timeout(30_000) }).catch(
      (error) => ({ ok: false, status: error.name }),
    );
    if (response.ok) return response.json();
    // Never pass what was not checked.
    if (attempt === 3) throw new Error(`${new URL(url).host} answered ${response.status}`);
    await new Promise((resolve) => setTimeout(resolve, 2000 * attempt));
  }
}

async function dart(packages) {
  const found = [];
  const queue = [...packages];
  const worker = async () => {
    for (let next; (next = queue.pop()); ) {
      const [name, version] = next;
      const { advisories = [] } = await get(`https://pub.dev/api/packages/${name}/advisories`, {
        headers: { accept: "application/vnd.pub.v2+json" },
      });
      for (const a of advisories) {
        if (affects(a, name, version)) found.push({ id: a.id, name, version, title: a.summary });
      }
    }
  };
  await Promise.all(Array.from({ length: 8 }, worker));
  return found;
}

async function deno(wanted) {
  const answer = await get("https://registry.npmjs.org/-/npm/v1/security/advisories/bulk", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify(wanted),
  });
  return Object.entries(answer).flatMap(([name, list]) =>
    list
      // As `npm audit --audit-level=high` for the website.
      .filter((a) => a.severity === "high" || a.severity === "critical")
      .map((a) => ({ id: a.url.split("/").pop(), name, version: a.vulnerable_versions, title: a.title })),
  );
}

async function main() {
  const read = (path) => readFileSync(fileURLToPath(new URL(`../../${path}`, import.meta.url)), "utf8");
  const pub = pubPackages(read("apps/mobile/pubspec.lock"));
  const npm = denoPackages(read("supabase/functions/deno.lock"));
  // A lock that reads as empty is a parser gone wrong, not a clean bill.
  if (pub.length === 0 || Object.keys(npm).length === 0) throw new Error("a lock file read as empty");
  const found = [...(await dart(pub)), ...(await deno(npm))].filter((f) => !ACCEPTED[f.id]);
  console.log(`checked ${pub.length} Dart and ${Object.keys(npm).length} function packages`);
  for (const f of found) console.log(`${f.id}  ${f.name} ${f.version}: ${f.title}`);
  if (found.length > 0) process.exitCode = 1;
  else console.log("no known vulnerabilities");
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) await main();
