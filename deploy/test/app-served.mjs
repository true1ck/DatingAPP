// Runs the app's own browser checks (scripts/e2e/app) against the web client this
// install serves, behind its proxy and content policy, instead of a local build:
//   MILA_ENV_FILE=... node --import ./deploy/test/app-served.mjs scripts/e2e/app/mutual_yes.mjs
import { register } from "node:module";

register("./app-served-hooks.mjs", import.meta.url);
