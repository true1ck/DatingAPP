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
    this.page.waitForURL = async (match, options) => {
      if (typeof match !== "function") return wait(match, options);
      const there = (url) => match(new URL(inside(url.pathname) + url.search, url));
      const end = Date.now() + (options?.timeout ?? 30_000);
      for (;;) {
        await wait(there, { ...options, timeout: Math.max(1, end - Date.now()) });
        // The app may pass through a remembered screen before it has the server's
        // answer: arriving means still being there a second later.
        await this.page.waitForTimeout(1000);
        if (there(new URL(this.page.url()))) return;
      }
    };
  }

  path() {
    return inside(super.path());
  }
}
