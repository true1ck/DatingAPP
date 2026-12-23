// The app checks' driver, told that the app lives under /app/ here: the checks
// compare paths as the app's own routes, without that prefix.
import * as theirs from "../../scripts/e2e/app/driver.mjs";
import { watch } from "./app-served-support.mjs";

export * from "../../scripts/e2e/app/driver.mjs";

const inside = (path) => path.replace(/^\/app(?=\/|$)/, "") || "/";

export class App extends theirs.App {
  async open(path) {
    watch(this.context);
    await super.open(path);
    const wait = this.page.waitForURL.bind(this.page);
    this.page.waitForURL = (match, options) =>
      wait(
        typeof match === "function" ? (url) => match(new URL(inside(url.pathname) + url.search, url)) : match,
        options,
      );
  }

  path() {
    return inside(super.path());
  }
}
