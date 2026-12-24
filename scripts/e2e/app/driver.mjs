// One tab of the app for the journeys that go through its own screens, from
// signed out onwards: what support.mjs does for a member already signed in.
import { mkdirSync } from "node:fs";
import { join } from "node:path";

const escape = (text) => text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

/**
 * The app in one tab, driven through the semantics tree it publishes, which is
 * what a screen reader sees.
 */
export class App {
  constructor(context, origin, shots) {
    this.context = context;
    this.origin = origin;
    this.shots = shots;
    this.errors = [];
  }

  /** Opens the app at `path`, as starting it afresh does. */
  async open(path = "/") {
    this.page = await this.context.newPage();
    this.page.on("pageerror", (error) => this.errors.push(String(error)));
    await this.page.goto(`${this.origin}${path}`);
    await this.page.locator("flt-semantics-host flt-semantics").first().waitFor({
      state: "attached",
      timeout: 60_000,
    });
  }

  /** Closes the tab and starts the app again, keeping what the device kept. */
  async restart() {
    await this.page.close();
    await this.open("/");
  }

  path() {
    return new URL(this.page.url()).pathname;
  }

  async arrive(path) {
    await this.page.waitForURL((url) => url.pathname === path, { timeout: 30_000 });
  }

  /** The first thing whose words match, by role when one is given. */
  find(words, role) {
    const name = words instanceof RegExp ? words : new RegExp(escape(words));
    return role
      ? this.page.getByRole(role, { name }).first()
      : this.page.getByText(name).or(this.page.getByLabel(name)).first();
  }

  async see(words, role) {
    await this.find(words, role).waitFor({ state: "attached", timeout: 30_000 });
  }

  async tap(words, role = "button") {
    const target = this.find(words, role);
    await target.waitFor({ state: "attached", timeout: 30_000 });
    await this.#press(target);
  }

  /**
   * Presses no faster than a person: the app takes a second press on the same
   * spot, just after a screen has changed, for a double tap and drops it.
   */
  async #press(target) {
    const early = (this.pressed ?? 0) + 750 - Date.now();
    if (early > 0) await this.page.waitForTimeout(early);
    await target.click();
    this.pressed = Date.now();
  }

  /** Picks an answer, whichever kind of control offers it. */
  async choose(words) {
    const name = words instanceof RegExp ? words : new RegExp(escape(words));
    const target = ["radio", "checkbox", "button"]
      .map((role) => this.page.getByRole(role, { name }))
      .reduce((all, one) => all.or(one))
      .first();
    await target.waitFor({ state: "attached", timeout: 30_000 });
    await this.#press(target);
  }

  async type(label, text) {
    const field = this.page.getByRole("textbox", { name: new RegExp(escape(label)) }).first();
    await field.click();
    // The engine moves the browser's focus a frame after the click.
    await this.page.waitForTimeout(150);
    await this.page.keyboard.type(text, { delay: 15 });
    await this.page.waitForTimeout(150);
  }

  /** A picture for a person to look at, when SHOTS names a folder. */
  async shot(name) {
    if (!this.shots) return;
    mkdirSync(this.shots, { recursive: true });
    // Let transitions and images settle.
    await this.page.waitForTimeout(900);
    await this.page.screenshot({ path: join(this.shots, `${name}.png`) });
  }
}
