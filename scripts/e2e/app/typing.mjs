// Text fields keep taking text in the web build, as a phone browser drives it:
// an iPhone's user agent and platform, touch, and taps on whole-number points,
// which the engine takes for a screen reader's click. And as a foldable does,
// opened and closed in the middle of a sentence.
//
//   supabase start, then in apps/mobile:
//     flutter build web --release --no-web-resources-cdn \
//       --dart-define=SUPABASE_URL=<API_URL> --dart-define=SUPABASE_PUBLISHABLE_KEY=<PUBLISHABLE_KEY>
//   node scripts/e2e/app/typing.mjs
//
// WEB_DIR points at another build. Chromium with an iPhone's identity: it is
// not Safari, so a real iPhone is still worth a try before a release.
import { chromium, devices } from "playwright";
import { check, finish, until } from "../lib.mjs";
import { bookedPair, cleanUpPair, openApp, press, psql, said, see, serveApp, sleep } from "./support.mjs";

const app = await serveApp();
const browser = await chromium.launch();
let pair;
try {
  pair = await bookedPair();
  const { asha, dateId } = pair;

  for (const platform of ["iPhone", "desktop"]) {
    const phone = platform === "iPhone";
    const page = await openApp(browser, app, asha, "/you", {
      viewport: { width: 375, height: 667 },
      ...(phone ? { userAgent: devices["iPhone 13"].userAgent, isMobile: true, hasTouch: true } : {}),
    });
    if (phone) {
      // The engine reads the platform, not the user agent, to tell an iPhone.
      await page.addInitScript(() => Object.defineProperty(Navigator.prototype, "platform", { get: () => "iPhone" }));
    }
    // Into the chat by the app's own button, so that there is a page to go back to.
    await page.goto(`${app.url}/dates/${dateId}`);
    await press(page, "Message");
    await page.locator("textarea").first().waitFor({ state: "attached", timeout: 30_000 });
    await sleep(1500);

    const field = page.locator("textarea").first();
    const send = page.getByRole("button", { name: "Send" });
    const touch = async (target) => {
      const box = await target.boundingBox();
      const [x, y] = [Math.round(box.x + box.width / 2), Math.round(box.y + box.height / 2)];
      if (phone) await page.touchscreen.tap(x, y);
      else await page.mouse.click(x, y);
      await sleep(700);
    };
    const type = async (text) => {
      await page.keyboard.type(text, { delay: 15 });
      await sleep(500);
    };
    // Send turns on only when the app itself has the words.
    const ready = async (name) => check(`${platform}: ${name}`, await send.isEnabled(), await field.inputValue());
    const sent = async (body) => {
      const stored = await until(
        () => psql(`select 1 from public.messages where body = '${body}'`) === "1",
        20,
      );
      check(`${platform}: "${body}" was sent whole`, Boolean(stored), await field.inputValue());
    };

    await touch(field);
    await type(`${platform} one`);
    await ready("the first message is taken");
    await touch(send);
    await sent(`${platform} one`);
    check(`${platform}: the keyboard stays after Send`,
      await page.evaluate(() => document.activeElement?.tagName === "TEXTAREA"),
      await page.evaluate(() => document.activeElement?.tagName));
    await type(`${platform} two`);
    await ready("the next message is taken without a tap");
    await touch(send);
    await sent(`${platform} two`);
    await touch(field);
    await type(`${platform} three`);
    await ready("and after tapping the field again");

    // The very bottom edge of the field is still the field.
    const edge = await field.boundingBox();
    const at = [Math.round(edge.x + edge.width / 2), Math.floor(edge.y + edge.height) - 1];
    if (phone) await page.touchscreen.tap(...at);
    else await page.mouse.click(...at);
    await sleep(700);
    check(`${platform}: a tap on the bottom edge keeps the keyboard`,
      await page.evaluate(() => document.activeElement?.tagName === "TEXTAREA"),
      await page.evaluate(() => document.activeElement?.tagName));

    // The iPhone keyboard's "Done", or switching apps: focus goes, the app is
    // not told.
    await page.evaluate(() => document.activeElement.blur());
    await sleep(700);
    await touch(field);
    await type(" four");
    await touch(send);
    await sent(`${platform} three four`);

    // Another button while typing: whatever it does, the field works after it.
    await type("five");
    await touch(page.getByRole("button", { name: "Safety" }));
    await see(page, "Report or block Ravi");
    // Back, with a sheet open, closes the sheet and nothing else.
    await page.goBack();
    await sleep(1500);
    check(`${platform}: Back closes the sheet`, (await said(page, "Report or block Ravi").count()) === 0);
    check(`${platform}: and stays on the chat`, new URL(page.url()).pathname === `/dates/${dateId}/chat`, page.url());
    await touch(field);
    await type(" six");
    await touch(send);
    await sent("five six");
    // With no sheet open, Back is the browser's own again.
    await page.goBack();
    await sleep(1500);
    check(`${platform}: Back then leaves the chat`, new URL(page.url()).pathname === `/dates/${dateId}`, page.url());

    check(`${platform}: no script errors`, !page.problems.some((p) => !/^\d{3} /.test(p)), page.problems);
    await page.context().close();
    psql(`delete from public.messages where conversation_id in
          (select id from public.conversations where date_id = '${dateId}')`);
  }

  // Unfolded and folded while typing (a Galaxy Fold, an iPad's split view): the
  // app takes the new size, and typing carries on where it was, without a tap.
  for (const platform of ["Android", "iPhone"]) {
    const closed = { width: 344, height: 882 };
    const opened = { width: 884, height: 1104 };
    const page = await openApp(browser, app, asha, "/you", {
      viewport: closed,
      userAgent: devices[platform === "Android" ? "Galaxy S9+" : "iPhone 13"].userAgent,
      isMobile: true,
      hasTouch: true,
    });
    if (platform === "iPhone") {
      await page.addInitScript(() => Object.defineProperty(Navigator.prototype, "platform", { get: () => "iPhone" }));
    }
    const tap = async (target) => {
      await target.evaluate((element) => element.scrollIntoView({ block: "center" }));
      const box = await target.boundingBox();
      await page.touchscreen.tap(Math.round(box.x + box.width / 2), Math.round(box.y + box.height / 2));
      await sleep(900);
    };
    const type = async (text) => {
      await page.keyboard.type(text, { delay: 15 });
      await sleep(500);
    };
    const resize = async (size) => {
      await page.setViewportSize(size);
      await sleep(1500);
    };

    await page.goto(`${app.url}/dates/${dateId}/chat`);
    const field = page.locator("textarea").first();
    const send = page.getByRole("button", { name: "Send" });
    await field.waitFor({ state: "attached", timeout: 30_000 });
    await sleep(1500);
    await tap(field);
    await type(`${platform} seven`);
    await resize(opened);
    const unfolded = await send.boundingBox();
    check(`${platform}: unfolding while typing reflows the app`, unfolded.x > closed.width, unfolded);
    await type(" eight");
    await resize(closed);
    const folded = await send.boundingBox();
    check(`${platform}: and folding it again does too`, folded.x + folded.width <= closed.width, folded);
    await type(" nine");
    const whole = await field.inputValue();
    check(`${platform}: what is typed after either arrives`, whole === `${platform} seven eight nine`, whole);
    await tap(send);
    const stored = await until(
      () => psql(`select 1 from public.messages where body = '${platform} seven eight nine'`) === "1",
      20,
    );
    check(`${platform}: and is sent whole`, Boolean(stored), await field.inputValue());

    // A field of one line, with the caret in the middle: it stays there, and
    // nothing is selected for the next letter to replace.
    await page.goto(`${app.url}/you/edit/basics/5`);
    const job = page.getByRole("textbox", { name: "Job title" });
    await job.waitFor({ state: "attached", timeout: 30_000 });
    await sleep(1500);
    await tap(job);
    await type("Desiner");
    for (let i = 0; i < 3; i++) await page.keyboard.press("ArrowLeft");
    await sleep(500);
    await resize(opened);
    await type("g");
    const title = await job.inputValue();
    check(`${platform}: a one-line field keeps its words and its caret`, title === "Designer", title);
    // The keyboard's "Done" and a tap again: nor is anything replaced then.
    await page.evaluate(() => document.activeElement.blur());
    await sleep(700);
    await tap(job);
    await type("X");
    const after = await job.inputValue();
    check(`${platform}: and after "Done" and a tap, adds to them`, after.replace("X", "") === "Designer" && after !== title, after);

    check(`${platform}: no script errors while folding`, !page.problems.some((p) => !/^\d{3} /.test(p)), page.problems);
    await page.context().close();
    psql(`delete from public.messages where conversation_id in
          (select id from public.conversations where date_id = '${dateId}')`);
  }
} finally {
  await browser.close();
  app.close();
  if (pair) cleanUpPair(pair);
}
finish();
