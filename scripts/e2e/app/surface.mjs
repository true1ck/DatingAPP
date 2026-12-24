// Every server call written in the app, checked against the running database
// and the functions folder: the function exists under that name, takes those
// arguments and may be run by a member; the table has those columns and a
// member holds the privilege the query needs. A renamed argument or a missing
// grant fails here rather than on somebody's phone.
//
//   supabase start
//   node scripts/e2e/app/surface.mjs      # from the repository root
//
// LIST=1 prints every call. It reads the Dart source, so a call must name its
// function, table and keys as literals (or through a helper of one file).
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { check, finish, psql } from "../lib.mjs";

const root = new URL("../../../", import.meta.url).pathname;
const lib = join(root, "apps/mobile/lib");

const files = readdirSync(lib, { recursive: true })
  .filter((f) => f.endsWith(".dart") && !f.startsWith("l10n/"))
  .map((f) => ({ name: f, text: uncomment(readFileSync(join(lib, f), "utf8")) }));

/** The source without its comments; strings are kept as they are. */
function uncomment(text) {
  return text.replace(
    /('(?:\\.|[^'\\\n])*'|"(?:\\.|[^"\\\n])*")|\/\/[^\n]*|\/\*[\s\S]*?\*\//g,
    (_, string) => string ?? "",
  );
}

/** The index of the bracket that closes the one at [open]. */
function closing(text, open) {
  let depth = 0;
  for (let i = open; i < text.length; i++) {
    const c = text[i];
    if (c === "'" || c === '"') {
      for (i++; text[i] !== c; i++) if (text[i] === "\\") i++;
    } else if ("([{".includes(c)) depth++;
    else if (")]}".includes(c) && --depth === 0) return i;
  }
  throw new Error(`unbalanced at ${open}`);
}

/** The top-level comma-separated parts of what is between two brackets. */
function parts(inner) {
  const found = [];
  let start = 0;
  for (let i = 0; i < inner.length; i++) {
    const c = inner[i];
    if (c === "'" || c === '"') {
      for (i++; inner[i] !== c; i++) if (inner[i] === "\\") i++;
    } else if ("([{".includes(c)) i = closing(inner, i);
    else if (c === ",") {
      found.push(inner.slice(start, i));
      start = i + 1;
    }
  }
  found.push(inner.slice(start));
  return found.map((p) => p.trim()).filter(Boolean);
}

/** The keys of a map literal, or null when [source] is not one. */
function keys(source) {
  const map = source.replace(/^const\s*(<[^{]*>)?\s*/, "");
  if (!map.startsWith("{")) return null;
  return parts(map.slice(1, -1)).map((entry) => /^'([a-z_0-9]+)'\s*:/i.exec(entry)?.[1] ?? entry);
}

/** The keys a call sends: a literal, or what one file's helper is given. */
function sent(file, source) {
  if (!source) return [];
  const literal = keys(source.split("??")[0].trim().replace(/^body$/, source)) ??
    keys(source.split("??")[1]?.trim() ?? "");
  if (literal) return literal;
  if (!/^\w+$/.test(source)) return null;
  const helper = new RegExp(`(_\\w+)\\(Map<String, Object\\?> ${source}\\)`).exec(file.text)?.[1];
  if (!helper) return null;
  const all = new Set();
  for (const use of file.text.matchAll(new RegExp(`${helper}\\(\\{`, "g"))) {
    const open = use.index + use[0].length - 1;
    for (const key of keys(file.text.slice(open, closing(file.text, open) + 1))) all.add(key);
  }
  return all.size ? [...all] : null;
}

const rpcCalls = [];
const edgeCalls = [];
const queries = [];
const watches = [];
for (const file of files) {
  for (const m of file.text.matchAll(/_rpc\s*\.\s*(call|command|invoke)\s*(<[^()]*>)?\s*\(/g)) {
    const open = m.index + m[0].length - 1;
    const args = parts(file.text.slice(open + 1, closing(file.text, open)));
    const named = Object.fromEntries(
      args.map((a) => /^(\w+):\s*([\s\S]*)$/.exec(a)).filter(Boolean).map((a) => [a[1], a[2]]),
    );
    const name = /^'([\w-]+)'$/.exec(args[0])?.[1];
    if (!name) throw new Error(`${file.name}: a call without a literal name: ${args[0]}`);
    if (m[1] === "invoke") {
      edgeCalls.push({ file: file.name, name, keys: sent(file, named.body ?? named.fields) });
    } else {
      const source = m[1] === "command" ? args.slice(1).find((a) => !/^(true|false)$/.test(a)) : named.params;
      rpcCalls.push({ file: file.name, name, keys: sent(file, source) });
    }
  }
  for (const m of file.text.matchAll(/\.from\(\s*'(\w+)'\s*\)/g)) {
    // The rest of the chain: up to where the statement or the argument ends.
    let end = m.index + m[0].length;
    while (end < file.text.length && !";,)]}".includes(file.text[end])) {
      end = "([{".includes(file.text[end]) ? closing(file.text, end) + 1 : end + 1;
    }
    queries.push({ file: file.name, table: m[1], chain: file.text.slice(m.index, end) });
  }
  for (const m of file.text.matchAll(/watchRows\(\s*[\w.]+,\s*'(\w+)',?(\s*column:\s*'(\w+)')?/g)) {
    watches.push({ file: file.name, table: m[1], column: m[3] });
  }
}

/** `Type.columns`, as declared in whichever file holds the class. */
function columnsOf(type) {
  for (const file of files) {
    const from = file.text.search(new RegExp(`class ${type}\\b`));
    if (from < 0) continue;
    const found = /static const columns\s*=\s*((?:'[^']*'\s*)+);/.exec(file.text.slice(from));
    if (found) return [...found[1].matchAll(/'([^']*)'/g)].map((s) => s[1]).join("");
  }
  throw new Error(`no columns for ${type}`);
}

const json = (sql) => JSON.parse(psql(`select coalesce(json_agg(t), '[]') from (${sql}) t`));
const functions = json(`select p.proname as name,
    coalesce(p.proargnames[1:p.pronargs], '{}') as args,
    p.pronargs - p.pronargdefaults as required,
    has_function_privilege('authenticated', p.oid, 'execute') as member
  from pg_proc p where p.pronamespace = 'public'::regnamespace`);
const columns = json(`select c.table_name as table, c.column_name as column,
    has_column_privilege('authenticated', format('public.%I', c.table_name), c.column_name, 'SELECT') as select,
    has_column_privilege('authenticated', format('public.%I', c.table_name), c.column_name, 'UPDATE') as update
  from information_schema.columns c where c.table_schema = 'public'`);
const published = json(
  "select tablename from pg_publication_tables where pubname = 'supabase_realtime'",
).map((r) => r.tablename);

for (const call of rpcCalls) {
  const found = functions.filter((f) => f.name === call.name);
  const fits = call.keys && found.some((f) =>
    f.member &&
    call.keys.every((k) => f.args.includes(k)) &&
    f.args.slice(0, f.required).every((a) => call.keys.includes(a))
  );
  if (process.env.LIST || !fits) {
    check(`rpc ${call.name}(${call.keys?.join(", ") ?? "?"}) [${call.file}]`, fits, found);
  }
}

for (const call of edgeCalls) {
  const handler = ["handler.ts", "index.ts"]
    .map((f) => join(root, "supabase/functions", call.name, f))
    .filter(existsSync)
    .map((f) => readFileSync(f, "utf8"))
    .join("\n");
  const fits = handler !== "" && (call.keys ?? []).every((k) => new RegExp(`\\b${k}\\b`).test(handler));
  if (process.env.LIST || !fits) {
    check(`function ${call.name}(${call.keys?.join(", ") ?? "?"}) [${call.file}]`, fits);
  }
}

const filters = /\.(?:eq|neq|gt|gte|lt|lte|isFilter|inFilter|order)\(\s*'(\w+)'/g;
for (const query of queries) {
  const select = /\.select\(\s*([^)]*)\)/.exec(query.chain)?.[1].trim();
  const read = [...query.chain.matchAll(filters)].map((f) => f[1]);
  if (select) {
    const list = select.startsWith("'")
      ? [...select.matchAll(/'([^']*)'/g)].map((s) => s[1]).join("")
      : columnsOf(select.split(".")[0]);
    read.push(...list.split(",").map((c) => c.trim()));
  }
  const write = /\.(?:update|upsert|insert)\(\s*\{/.exec(query.chain);
  let written = [];
  if (write) {
    const open = write.index + write[0].length - 1;
    written = keys(query.chain.slice(open, closing(query.chain, open) + 1));
  } else if (/\.update\(\s*changes\.toJson\(\)/.test(query.chain)) {
    // ProfileChanges: every key its setters write.
    const source = files.find((f) => /class ProfileChanges\b/.test(f.text)).text;
    const body = source.slice(source.search(/class ProfileChanges\b/));
    written = [...body.slice(0, closing(body, body.indexOf("{")) + 1).matchAll(/_fields\['(\w+)'\]\s*=/g)]
      .map((k) => k[1]);
    check("the profile changes are read from their source", written.length > 10);
  } else if (/\.(update|upsert|insert)\(/.test(query.chain)) {
    check(`${query.table}: a write whose keys are not literal [${query.file}]`, false, query.chain);
  }
  const wrong = [
    ...read.filter((c) => !columns.some((x) => x.table === query.table && x.column === c && x.select)),
    ...written.filter((c) => !columns.some((x) => x.table === query.table && x.column === c && x.update)),
  ];
  if (process.env.LIST || wrong.length) {
    check(`table ${query.table} read(${read}) write(${written}) [${query.file}]`, !wrong.length, wrong);
  }
}

for (const watch of watches) {
  const fits = published.includes(watch.table) &&
    (!watch.column || columns.some((x) => x.table === watch.table && x.column === watch.column));
  if (process.env.LIST || !fits) check(`changes of ${watch.table} [${watch.file}]`, fits, published);
}

check(
  `the app's ${rpcCalls.length} database calls, ${edgeCalls.length} function calls, ` +
    `${queries.length} table queries and ${watches.length} change feeds were checked`,
  rpcCalls.length > 40 && edgeCalls.length > 4 && queries.length > 15 && watches.length >= 3,
);
finish();
