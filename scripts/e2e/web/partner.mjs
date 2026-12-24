// Partners, through a browser, from the invitation to the door: an owner adds,
// vets and invites a host; the host makes an event with a picture, staff send it
// back and then approve it; guests are checked in by camera and by typed code;
// then codes, money, and what another host can't see. Run with the local stack
// and the web app up: npm run e2e:web
// SHOTS=<folder> also saves screenshots at 360, 768 and 1280 wide.
import { randomUUID } from "node:crypto";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { inflateSync } from "node:zlib";
import jsQR from "jsqr";
import { chromium } from "playwright";
import qrcode from "qrcode-generator";
import { received, startFakes } from "../lib.mjs";
import {
  check,
  cleanUp,
  createStaff,
  createUser,
  finish,
  look,
  member,
  psql,
  signInWithLink,
  sleep,
  TINY_JPEG,
  watchPolicy,
  web,
} from "./lib.mjs";

const PHONES = [1, 2, 3, 4, 5, 6, 7].map((n) => `91980000006${n}`);
const PARTNER = "E2E Chai Run Club";
const RIVAL = "E2E Other Hosts";
const CAFE = "E2E Run Cafe";
const TITLE = "E2E Sunrise Run";

const OURS = `(select id from public.partners where contact_email in ('cafe@e2e.test', 'second@e2e.test'))`;

function clean() {
  psql(`set storage.allow_delete_query = 'true';
        delete from public.dates where slot_id in (select s.id from public.venue_slots s
          join public.venues v on v.id = s.venue_id where v.name = '${CAFE}');
        delete from storage.objects where bucket_id = 'event-assets' and split_part(name, '/', 1) in (
          select id::text from public.events where partner_id in ${OURS});
        delete from public.partner_ledger where partner_id in ${OURS};
        delete from public.partner_codes where partner_id in ${OURS};
        delete from public.events where partner_id in ${OURS};
        delete from public.ops_alerts where context ->> 'venue_id' in (
          select id::text from public.venues where name = '${CAFE}');
        delete from public.notifications where kind like 'cafe%';
        delete from public.venues where name = '${CAFE}';`);
  cleanUp(PHONES);
}

const isoDay = (offset) =>
  new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Kolkata" }).format(
    new Date(Date.now() + offset * 86_400_000),
  );

const siteBefore = psql("select value::text from public.app_config where key = 'site_url'");
const scratch = mkdtempSync(join(tmpdir(), "mila-partner-"));
const browsers = [];
const blocked = [];

async function launch(options = {}) {
  const browser = await chromium.launch(options);
  browsers.push(browser);
  return browser;
}

async function visitor(browser, options = {}) {
  const context = await browser.newContext({ viewport: { width: 1280, height: 900 }, ...options });
  const page = await context.newPage();
  if (options.javaScriptEnabled !== false) {
    const seen = await watchPolicy(page);
    blocked.push(seen);
  }
  return { context, page };
}

const path = (page) => new URL(page.url()).pathname;
/** Whether it comes to be on screen: some text is also in the menu a wide screen hides. */
const visible = async (locator) => {
  const shown = locator.filter({ visible: true }).first();
  await shown.waitFor({ timeout: 10_000 }).catch(() => {});
  return (await shown.count()) > 0;
};
const says = (page, text) => visible(page.getByText(text, { exact: false }));

/** The sign-in link: on the page when no mail could be sent, else from the stand-in. */
async function invitedLink(page, email) {
  const shown = page.getByLabel("Sign-in link");
  const mailed = page.getByText(`We emailed ${email}`);
  await shown.or(mailed).waitFor();
  if (await shown.count()) return shown.inputValue();
  const mail = (await received("email")).findLast((m) => m.to.includes(email));
  return mail.text.match(/https?:\S+token_hash=\S+/)[0];
}

/** The grey pixels of a downloaded QR picture, read back. */
function readQr(png) {
  const side = png.readUInt32BE(16);
  const idat = png.indexOf("IDAT");
  const rows = inflateSync(png.subarray(idat + 4, idat + 4 + png.readUInt32BE(idat - 4)));
  const data = new Uint8ClampedArray(side * side * 4);
  for (let y = 0; y < side; y++) {
    for (let x = 0; x < side; x++) {
      const grey = rows[y * (side + 1) + 1 + x];
      data.set([grey, grey, grey, 255], (y * side + x) * 4);
    }
  }
  return jsQR(data, side, side)?.data;
}

/** A video of a ticket held still, for Chromium to use as its camera. */
function cameraFile(text) {
  const code = qrcode(0, "M");
  code.addData(text);
  code.make();
  const size = code.getModuleCount();
  const [width, height, scale] = [640, 480, 10];
  const left = Math.floor((width - size * scale) / 2);
  const top = Math.floor((height - size * scale) / 2);
  const luma = Buffer.alloc(width * height, 235);
  for (let y = 0; y < size * scale; y++) {
    for (let x = 0; x < size * scale; x++) {
      if (code.isDark(Math.floor(y / scale), Math.floor(x / scale))) {
        luma[(top + y) * width + left + x] = 16;
      }
    }
  }
  const frame = Buffer.concat([Buffer.from("FRAME\n"), luma, Buffer.alloc((width * height) / 2, 128)]);
  const file = join(scratch, "ticket.y4m");
  writeFileSync(
    file,
    Buffer.concat([
      Buffer.from(`YUV4MPEG2 W${width} H${height} F10:1 Ip A1:1 C420jpeg\n`),
      ...Array(5).fill(frame),
    ]),
  );
  return file;
}

try {
  // Invitations and mail are read from the stand-ins.
  await startFakes();
  clean();
  psql(`update public.app_config set value = to_jsonb('${web}'::text) where key = 'site_url'`);
  await createStaff("owner@e2e.test", "owner");
  await createStaff("support@e2e.test", "support");
  const browser = await launch();

  // ------------------------------------------------------- staff add a partner
  const owner = await visitor(browser);
  await signInWithLink(owner.page, "owner@e2e.test");
  await owner.page.goto(`${web}/admin/partners/new`);
  const fill = async (label, value) => owner.page.getByLabel(label, { exact: true }).fill(value);
  await fill("Partner name", PARTNER);
  await owner.page.getByLabel("Kind", { exact: true }).selectOption("run_club");
  await owner.page.getByLabel("City", { exact: true }).selectOption("blr");
  await fill("Contact email", "cafe@e2e.test");
  await fill("Share of date passes (%)", "80");
  await fill("For how many months", "12");
  await owner.page.getByRole("button", { name: "Add partner" }).click();
  check("a share over half is refused, and the rest is kept",
    (await says(owner.page, "Share: 0 to 50 percent.")) &&
      (await owner.page.getByLabel("Partner name").inputValue()) === PARTNER);
  await fill("Share of date passes (%)", "12.5");
  await owner.page.getByRole("button", { name: "Add partner" }).click();
  await owner.page.waitForURL(/\/admin\/partners\/[0-9a-f-]{36}\?done=created/);
  const partnerUrl = `${web}${path(owner.page)}`;
  const partnerId = path(owner.page).split("/").at(-1);
  check("the owner adds a partner, not yet vetted", await says(owner.page, "Not vetted"));

  for (const box of await owner.page.getByRole("checkbox").all()) await box.check();
  await owner.page.getByLabel(/^Note/).fill("Spoke on video.");
  await owner.page.getByRole("button", { name: "Record vetting" }).click();
  check("vetting makes them live", await says(owner.page, "Vetting recorded. The partner is live."));

  // ------------------------------------------------------------------ invites
  const rivalId = psql(`insert into public.partners (name, kind, city_code, contact_email)
                        values ('${RIVAL}', 'community', 'blr', 'second@e2e.test') returning id`)
    .split("\n")[0];
  const rivalUser = await createUser("both@e2e.test");
  psql(`insert into public.partner_users (user_id, partner_id) values ('${rivalUser}', '${rivalId}')`);
  psql(`insert into public.partner_codes (code, partner_id) values ('E2ERIVAL', '${rivalId}')`);

  await owner.page.goto(partnerUrl);
  await owner.page.getByLabel("Work email", { exact: true }).fill("both@e2e.test");
  await owner.page.getByRole("button", { name: "Invite" }).click();
  check("someone on another partner is not moved, and no link is shown",
    (await says(owner.page, "already opens another partner")) &&
      (await owner.page.getByLabel("Sign-in link").count()) === 0);

  await owner.page.getByLabel("Work email", { exact: true }).fill("host@e2e.test");
  await owner.page.getByRole("button", { name: "Invite" }).click();
  const link = await invitedLink(owner.page, "host@e2e.test");
  check("the host's link points at this site", link.startsWith(`${web}/auth/confirm?token_hash=`), link.split("?")[0]);
  const invitation = (await received("email")).findLast((m) => m.to.includes("host@e2e.test"));
  if (invitation) {
    check("the invitation says who it is from and for",
      invitation.subject.includes(PARTNER) && /dating app/.test(invitation.text) &&
        invitation.text.includes(`${web}/login`), [invitation.subject, invitation.text]);
  }
  await owner.page.goto(partnerUrl);
  check("they are listed as never signed in",
    (await says(owner.page, "host@e2e.test")) && (await says(owner.page, "Never")));
  await look(owner.page, "partner-admin");

  // ------------------------------------------------------- the host signs in
  const host = await visitor(browser);
  const page = host.page;
  await page.goto(link);
  await page.getByRole("button", { name: "Sign in" }).click();
  await page.waitForURL((url) => url.pathname === "/partner");
  check("the invited host lands on their dashboard",
    await visible(page.getByRole("heading", { level: 1, name: PARTNER })));
  await page.goto(`${web}/admin/partners`);
  check("and can't open the admin pages", path(page) === "/no-access", path(page));

  await page.goto(`${web}/partner`);
  check("with nobody brought yet, the page says what to do",
    await says(page, "Share your link to bring your first members."));
  await page.getByRole("button", { name: "Make your link" }).click();
  await visible(page.getByRole("img", { name: "QR code of your link" }));
  const referral = psql(`select code from public.partner_codes
                         where partner_id = '${partnerId}' and event_id is null`);
  check("their link is made, and drawn as a QR code",
    (await says(page, `${web}/p/${referral}`)) &&
      (await page.getByRole("img", { name: "QR code of your link" }).count()) === 1);
  const [download] = await Promise.all([
    page.waitForEvent("download"),
    page.getByRole("link", { name: `Download QR for ${referral}` }).click(),
  ]);
  check("the QR picture downloads under the code's name",
    download.suggestedFilename() === `mila-${referral}.png`, download.suggestedFilename());
  check("and reads back as the link",
    readQr(readFileSync(await download.path())) === `${web}/p/${referral}`);
  check("another host's code gives no picture",
    (await page.request.get(`${web}/partner/codes/E2ERIVAL/qr`)).status() === 404);
  await look(page, "partner-overview");

  // ----------------------------------------------------------------- an event
  psql(`insert into public.venues (name, city_code, area_id, address)
        select '${CAFE}', 'blr', id, '9 Park Road' from public.areas
        where city_code = 'blr' order by name limit 1`);
  await page.goto(`${web}/partner/events/new`);
  await page.getByLabel("Title", { exact: true }).fill(TITLE);
  await page.getByLabel("Description (optional)", { exact: true }).fill("Five easy kilometres. Call 98765 43210.");
  await page.getByLabel("Date", { exact: true }).fill(isoDay(3));
  await page.getByLabel("Starts", { exact: true }).fill("07:00");
  await page.getByLabel("Ends", { exact: true }).fill("09:00");
  await page.getByLabel("Places", { exact: true }).fill("10");
  await page.getByLabel("Price at the door (₹)", { exact: true }).fill("200");
  await page.getByRole("button", { name: "Send for approval" }).click();
  check("sending needs a café", await says(page, "Café: pick one from the list."));
  const venue = psql(`select id from public.venues where name = '${CAFE}'`);
  await page.getByLabel("Café", { exact: true }).selectOption(venue);
  await page.getByRole("button", { name: "Send for approval" }).click();
  check("a phone number in the words is refused, and what was typed stays",
    (await says(page, "Leave phone numbers, links and handles out")) &&
      (await page.getByLabel("Title", { exact: true }).inputValue()) === TITLE &&
      (await page.getByLabel("Date", { exact: true }).inputValue()) === isoDay(3));
  await page.getByLabel("Description (optional)", { exact: true }).fill("Five easy kilometres, then coffee.");
  await page.getByLabel("Picture (optional)", { exact: true }).setInputFiles({
    name: "run.jpg",
    mimeType: "image/jpeg",
    buffer: TINY_JPEG,
  });
  await look(page, "partner-event-form");
  await page.getByRole("button", { name: "Save draft" }).click();
  await page.waitForURL(/\/partner\/events\/[0-9a-f-]{36}\?done=draft/);
  const eventId = path(page).split("/").at(-1);
  const stored = () =>
    psql(`select concat_ws('|', price_paise, to_char(starts_at at time zone 'Asia/Kolkata', 'HH24:MI'),
            (submitted_at is not null)::text, (approved_at is not null)::text,
            (image_path like id || '/%')::text) from public.events where id = '${eventId}'`);
  check("saved as a draft, in Indian time, with its picture",
    stored() === "20000|07:00|false|false|true", stored());
  const picture = page.getByRole("img", { name: `Picture of ${TITLE}` });
  await picture.waitFor();
  await page.waitForLoadState("networkidle");
  check("the picture shows", (await picture.evaluate((img) => img.naturalWidth)) > 0);

  await page.getByRole("link", { name: "Edit" }).click();
  await page.getByLabel("Youngest age", { exact: true }).fill("23");
  await page.getByRole("button", { name: "Send for approval" }).click();
  await page.waitForURL(/done=submitted/);
  check("edited and sent for approval",
    (await says(page, "Waiting for approval")) && (await says(page, "23 and over")));

  // ------------------------------------------------------------ staff decide
  await owner.page.goto(`${web}/admin`);
  check("the overview counts it", await says(owner.page, "events to approve"));
  await owner.page.goto(`${web}/admin/events`);
  const card = owner.page.getByRole("article").filter({ hasText: TITLE });
  check("staff see it with its café, price and host",
    (await visible(card.getByText(CAFE))) && (await visible(card.getByText("₹200"))) &&
      (await visible(card.getByText(PARTNER))));
  await look(owner.page, "admin-events");
  await card.getByText("Ask for changes").click();
  await card.getByLabel("What needs to change (the host reads this)").fill("Say where to meet.");
  await card.getByRole("button", { name: "Send it back" }).click();
  check("sent back with a note", await says(owner.page, "Sent back."));

  await page.goto(`${web}/partner/events/${eventId}`);
  check("the host reads what to change",
    (await says(page, "Needs changes")) && (await says(page, "Say where to meet.")));
  await page.getByRole("button", { name: "Send for approval" }).click();
  await page.waitForURL(/done=submitted/);
  await owner.page.goto(`${web}/admin/events`);
  await card.getByRole("button", { name: "Approve" }).click();
  check("approved", await says(owner.page, "Approved. Members in that city can see it now."));

  await page.goto(`${web}/partner/events/${eventId}`);
  check("it is live", await visible(page.getByText("Live", { exact: true })));
  const change = () =>
    psql(`select concat_ws('|', capacity, coalesce(pending_change ->> 'description', '-'),
            (pending_submitted_at is not null)::text) from public.events where id = '${eventId}'`);
  const edit = async (label, value, button) => {
    await page.goto(`${web}/partner/events/${eventId}/edit`);
    await page.getByLabel(label, { exact: true }).fill(value);
    await page.getByRole("button", { name: button }).click();
    await page.waitForURL(/done=/);
  };
  await edit("Places", "12", "Save and send for approval");
  check("more places open at once", change() === "12|-|false" && /done=applied/.test(page.url()), change());
  await edit("Ends", "09:30", "Save without sending");
  check("a change can be written and not sent", await says(page, "Change not sent"));
  await page.getByRole("button", { name: "Drop this change" }).click();
  await page.waitForURL(/done=dropped/);
  check("and dropped", change() === "12|-|false", change());
  const words = "Five easy kilometres, then filter coffee.";
  await edit("Description (optional)", words, "Save and send for approval");
  check("other changes wait, while members see the event as it was",
    (await says(page, "Change waiting for approval")) && change() === `12|${words}|true` &&
      psql(`select description from public.events where id = '${eventId}'`) !== words, change());
  await look(page, "partner-event-change");
  await owner.page.goto(`${web}/admin/events`);
  check("staff are told what changed", await visible(card.locator("strong", { hasText: "description" })));
  await card.getByRole("button", { name: "Approve the change" }).click();
  check("and approve the change", await says(owner.page, "Change approved"));
  check("which members then see",
    psql(`select description from public.events where id = '${eventId}'`) === words, change());
  await page.goto(`${web}/partner/events/${eventId}`);
  await page.getByRole("button", { name: "Make an invite link" }).click();
  await page.waitForURL(/done=code/);
  check("the event gets an invite link", await says(page, `${web}/e/`));

  // -------------------------------------------------------------------- codes
  await page.goto(`${web}/partner/codes`);
  const make = async () => {
    await page.getByLabel("Your own word (optional)").fill("e2e run 1");
    await page.getByLabel("A name only you see (optional)").fill("Flyer at the counter");
    await page.getByLabel("Most people who can use it (optional)").fill("5");
    await page.getByRole("button", { name: "Make code" }).click();
  };
  await make();
  const row = page.getByRole("row").filter({ hasText: "E2ERUN1" });
  check("a code with their own word and name is listed",
    (await says(page, "Invite link made: E2ERUN1.")) &&
      (await visible(row.filter({ hasText: "0 of 5" }).filter({ hasText: "Flyer at the counter" }))));
  await make();
  check("the same word twice is refused, and nothing says it was made",
    (await says(page, "That code is in use.")) &&
      (await page.getByText("Invite link made").count()) === 0);
  const active = () => psql(`select is_active::text from public.partner_codes where code = 'E2ERUN1'`);
  await row.locator("summary", { hasText: "Switch off" }).click();
  await row.getByRole("button", { name: "Switch off E2ERUN1" }).click();
  check("a code is switched off, and its link goes",
    (await visible(row.filter({ hasText: "Switched off" }).filter({ hasText: "No link" }))) &&
      active() === "false", active());
  await row.getByRole("button", { name: "Switch on E2ERUN1" }).click();
  check("and switched on again",
    (await visible(row.filter({ hasText: "Working" }))) && active() === "true", active());
  await page.goto(`${web}/partner/codes`);
  await look(page, "partner-codes");
  await row.getByRole("link", { name: "Sheet to print for E2ERUN1" }).click();
  await page.waitForURL(/\/sheet$/);
  check("the sheet to print has the QR, the code and what Mila is",
    (await page.getByRole("img", { name: "QR code for E2ERUN1" }).count()) === 1 &&
      (await says(page, "dating app")) && (await says(page, "Join Mila through")));
  await page.emulateMedia({ media: "print" });
  check("and prints without the portal around it",
    (await page.getByRole("navigation", { name: "Sections" }).filter({ visible: true }).count()) === 0 &&
      (await page.getByText("Need help?").filter({ visible: true }).count()) === 0);
  await page.emulateMedia({ media: "screen" });
  await look(page, "partner-code-sheet");

  // ------------------------------------------------------------------- guests
  const people = [
    ["Asha", "woman"], ["Meera", "woman"], ["Ravi", "man"], ["Kiran", "man"],
    ["Dev", "man"], ["Farah", "woman"], ["Zoya", "woman"],
  ];
  const guests = {};
  for (const [i, [name, gender]] of people.entries()) {
    guests[name] = await member(
      PHONES[i],
      `first_name = '${name}', gender = '${gender}', city_code = 'blr',
       birth_date = date '1996-01-01', onboarding_state = 'active'`,
    );
  }
  const rsvp = (event, name, status = "going") =>
    psql(`insert into public.event_rsvps (event_id, user_id, status)
          values ('${event}', '${guests[name]}', '${status}') returning ticket_code`).split("\n")[0];
  const tickets = {};
  for (const name of ["Asha", "Meera", "Ravi", "Kiran", "Farah"]) tickets[name] = rsvp(eventId, name);
  tickets.Dev = rsvp(eventId, "Dev", "waitlisted");
  const otherEvent = (partner, title) =>
    psql(`insert into public.events (partner_id, city_code, title, starts_at, ends_at, capacity,
            submitted_at, approved_at)
          values ('${partner}', 'blr', '${title}', now() + interval '1 hour',
                  now() + interval '3 hours', 10, now(), now()) returning id`).split("\n")[0];
  tickets.Zoya = rsvp(otherEvent(partnerId, "E2E Second Run"), "Zoya");
  const rivalTicket = rsvp(otherEvent(rivalId, "E2E Rival Evening"), "Zoya");
  psql(`update public.events set starts_at = now() + interval '1 hour',
        ends_at = now() + interval '4 hours' where id = '${eventId}'`);

  await page.goto(`${web}/partner/events/${eventId}`);
  const list = page.getByRole("list", { name: "Guest list" });
  check("the host sees who is coming by first name",
    (await list.getByRole("listitem").count()) === 6 && (await says(page, "Waiting list")));
  const html = await page.content();
  check("and nothing that identifies them",
    ![...Object.values(guests), ...PHONES, ...Object.values(tickets)].some((v) => html.includes(v)));
  check("the split shows once five are going", await says(page, "3 women, 2 men"));
  await look(page, "partner-event");

  // ----------------------------------------------------------------- the door
  await page.getByRole("link", { name: "Open check-in" }).click();
  await page.waitForURL(/\/door$/);
  const box = page.getByLabel(/^Or type the ticket code/);
  const result = page.locator("[data-result]");
  const enter = async (code, title) => {
    await box.fill(code);
    await box.press("Enter");
    await visible(result.filter({ hasText: title }));
    return (await result.textContent().catch(() => "")) ?? "";
  };
  check("check-in starts at nobody", await says(page, "0 of 5 in"));
  check("a made-up code is refused",
    (await enter("notaticket12", "Not a valid ticket")).includes("Not a valid ticket"));
  check("a typed ticket lets them in, the box empties and the count moves",
    (await enter(tickets.Asha, "Asha is in")).includes("Asha is in") &&
      (await box.inputValue()) === "" && (await says(page, "1 of 5 in")));
  check("the same ticket twice says already",
    (await enter(tickets.Asha, "Already in at")).includes("Already in at"));
  check("someone on the waiting list is turned away",
    (await enter(tickets.Dev, "Not a valid ticket")).includes("Not a valid ticket"));
  check("a ticket for the host's other event says so",
    (await enter(tickets.Zoya, "Wrong event")).includes("Wrong event"));
  check("another host's ticket is just not valid",
    (await enter(rivalTicket, "Not a valid ticket")).includes("Not a valid ticket"));

  await host.context.setOffline(true);
  const offline = await enter(tickets.Meera, "No connection");
  check("without a connection it says so and keeps the code",
    offline.includes("No connection") && (await box.inputValue()) === tickets.Meera);
  await host.context.setOffline(false);
  await box.press("Enter");
  check("and works once back online", await visible(result.filter({ hasText: "Meera is in" })));
  await look(page, "partner-door");

  await page.getByRole("button", { name: "Scan with the camera" }).click();
  check("a refused camera says to type the code", await says(page, "type the code"));

  // A second phone at the door, with a ticket in front of its camera.
  const signedIn = await host.context.storageState();
  // The default headless build has no camera at all; the full one takes a file.
  const camera = await launch({
    channel: "chromium",
    args: [
      "--use-fake-device-for-media-stream",
      `--use-file-for-fake-video-capture=${cameraFile(tickets.Ravi)}`,
    ],
  });
  const phone = await visitor(camera, {
    storageState: signedIn,
    viewport: { width: 390, height: 844 },
    permissions: ["camera"],
  });
  await phone.page.goto(`${web}/partner/events/${eventId}/door`);
  await phone.page.getByRole("button", { name: "Scan with the camera" }).click();
  const scanned = phone.page.locator("[data-result]");
  check("the camera reads a ticket and lets them in",
    await visible(scanned.filter({ hasText: "Ravi is in" })));
  await sleep(6000);
  check("a ticket left in view is sent once",
    (await scanned.textContent()).includes("Ravi is in"), await scanned.textContent());
  if (process.env.SHOTS) {
    await phone.page.screenshot({ path: `${process.env.SHOTS}/partner-door-camera.png`, fullPage: true });
  }
  await phone.page.getByRole("button", { name: "Turn camera off" }).click();
  check("and the camera turns off",
    await phone.page.locator("video").evaluate((v) => v.srcObject === null));

  // Without scripts the typed code still checks someone in.
  const plain = await visitor(browser, { storageState: signedIn, javaScriptEnabled: false });
  await plain.page.goto(`${web}/partner/events/${eventId}/door`);
  await plain.page.getByLabel(/^Or type the ticket code/).fill(tickets.Kiran.toLowerCase());
  await plain.page.getByRole("button", { name: "Check in" }).click();
  check("without scripts a typed code works too, in small letters", await says(plain.page, "Kiran is in"));
  const present = () =>
    psql(`select count(*) from public.event_rsvps where event_id = '${eventId}'
          and checked_in_at is not null`);
  check("four are in", present() === "4", present());

  // A phone left at home: found by name, with a second press.
  await page.goto(`${web}/partner/events/${eventId}/door`);
  await enter(tickets.Dev, "Not a valid ticket");
  const rows = page.getByRole("list", { name: "Guest list" }).getByRole("listitem");
  await page.getByLabel("Find a guest by name").fill("far");
  check("a guest is found by typing part of their name",
    (await rows.count()) === 1 && (await rows.textContent()).includes("Farah"));
  const farah = rows.filter({ hasText: "Farah" });
  await farah.locator("summary").click();
  await farah.getByRole("button", { name: "Yes, Farah is here" }).click();
  await visible(result.filter({ hasText: "Farah is in" }));
  check("a guest without a ticket is checked in by name",
    (await says(page, "5 of 5 in")) && present() === "5", present());
  check("and the answer replaces what the last ticket said",
    (await result.count()) === 1 && !(await says(page, "Not a valid ticket")),
    await result.allTextContents());

  // ------------------------------------------------------- a new sign-in link
  await owner.page.goto(partnerUrl);
  await owner.page.getByRole("button", { name: "Send a new sign-in link to host@e2e.test" }).click();
  const again = await invitedLink(owner.page, "host@e2e.test");
  check("someone who has signed in can be sent a new link",
    again.startsWith(`${web}/auth/confirm?token_hash=`) && again !== link, again.split("?")[0]);

  // ------------------------------------------------------------ a hidden host
  const vetting = psql(`select vetting::text from public.partners where id = '${partnerId}'`);
  psql(`update public.partners set vetting = '{}', vetted_at = null where id = '${partnerId}'`);
  await page.goto(`${web}/partner`);
  check("a host whose checks aren't finished is told members can't see their events",
    (await says(page, "Members can't see your events.")) && (await says(page, "haven't finished checking")));
  psql(`update public.partners set vetting = '${vetting.replaceAll("'", "''")}'::jsonb,
          vetted_at = now() where id = '${partnerId}'`);

  // --------------------------------------------------- staff take an event down
  await owner.page.goto(`${web}/admin/events`);
  const second = owner.page.getByRole("listitem").filter({ hasText: "E2E Second Run" });
  await second.locator("summary", { hasText: "Cancel this event" }).click();
  await second.getByLabel("Why (the host reads this)").fill("The venue asked us to.");
  await second.getByRole("button", { name: "Cancel the event" }).click();
  await owner.page.waitForURL(/done=cancelled/);
  check("staff can cancel a live event",
    psql(`select (cancelled_at is not null)::text from public.events
          where title = 'E2E Second Run' and partner_id = '${partnerId}'`) === "true");

  // -------------------------------------------------------------------- money
  psql(`insert into public.partner_ledger (partner_id, amount_paise, created_at) values
        ('${partnerId}', 2475, now()), ('${partnerId}', -500, now()),
        ('${partnerId}', 1000, date_trunc('month', now()) - interval '10 days')`);
  await page.goto(`${web}/partner/earnings`);
  check("this month's lines and total",
    (await says(page, "₹24.75")) && (await says(page, "−₹5.00")) && (await says(page, "₹19.75")));
  check("and everything since they joined", await says(page, "₹29.75"));
  await look(page, "partner-earnings");
  await page.getByRole("navigation", { name: "Months" }).getByRole("link").nth(1).click();
  await page.waitForURL(/month=/);
  check("an earlier month can be read", await says(page, "₹10.00"));

  await page.goto(`${web}/partner/settings`);
  check("settings show what is on file",
    (await says(page, "12.5% of date passes")) && (await says(page, "12 months")) &&
      (await says(page, "Run club")));
  await look(page, "partner-settings");
  await page.goto(`${web}/partner/evnets`);
  check("a mistyped portal address keeps the menu and the help",
    (await says(page, "Page not found")) && (await says(page, "Need help?")) &&
      (await page.getByRole("navigation", { name: "Sections" }).count()) > 0);
  check("which says what to do if someone is in danger", await says(page, "call 112 first"));
  await page.goto(`${web}/partner/events`);
  await look(page, "partner-events");

  // -------------------------------------------------------------- cancelling
  await page.goto(`${web}/partner/events/${eventId}`);
  await page.getByText("Cancel this event").click();
  await page.getByLabel(/^Why it is cancelled/).fill("The park is closed.");
  await page.getByRole("button", { name: "Cancel the event" }).click();
  await page.waitForURL(/done=cancelled/);
  check("the host cancels, and is told what happened",
    (await says(page, "Guests are being sent a notification")) &&
      psql(`select (cancelled_at is not null)::text from public.events where id = '${eventId}'`) === "true");
  await page.goto(`${web}/partner/events/${eventId}/door`);
  check("a cancelled event has no check-in", await says(page, "Check-in works once an event is approved"));
  const poster = psql(`select code from public.partner_codes where event_id = '${eventId}' limit 1`);
  if (poster) {
    const passerby = await visitor(browser);
    await passerby.page.goto(`${web}/e/${poster}`);
    check("its printed link says the event was cancelled",
      await says(passerby.page, "This event was cancelled"), poster);
    await passerby.context.close();
  }

  // ----------------------------------------------- first dates at their café
  psql(`update public.venues set partner_id = '${partnerId}', first_date_menu = 'Two chais'
        where name = '${CAFE}'`);
  const [one, two] = [guests.Asha, guests.Ravi].sort();
  const slot = psql(`insert into public.venue_slots (venue_id, starts_at)
    select id, date_trunc('hour', now()) + interval '50 hours' from public.venues
    where name = '${CAFE}' returning id`).split("\n")[0];
  psql(`with i as (
          insert into public.introductions (city_code, a_id, b_id, status, note_for_a,
            note_for_b, final_score, sent_at, expires_at)
          values ('blr', '${one}', '${two}', 'mutual', 'a', 'b', 0.8, now(),
            now() + interval '48 hours') returning id)
        insert into public.dates (intro_id, slot_id, offered_slot_ids, status)
        select id, '${slot}', array['${slot}']::uuid[], 'booked' from i;
        update public.venue_slots set booked = 1 where id = '${slot}'`);
  const booking = psql(`select payload ->> 'to_email' from public.notifications
                        where kind = 'cafe_date_booked' order by 1`);
  check("the café is mailed about the booking", booking.includes("host@e2e.test"), booking);
  await page.goto(`${web}/partner`);
  await page.getByRole("navigation", { name: "Sections" }).filter({ visible: true })
    .getByRole("link", { name: "Dates" }).click();
  await page.waitForURL(/\/partner\/dates$/);
  const tables = page.locator("section[aria-labelledby=booked]").getByRole("listitem");
  const seen = await tables.first().innerText();
  check("and sees who is coming, by first name, with the order",
    /Asha and Ravi|Ravi and Asha/.test(seen) && (await says(page, "Two chais")), seen);
  const source = await page.content();
  check("and nothing else about them",
    ![guests.Asha, guests.Ravi, ...PHONES].some((v) => source.includes(v)));
  await look(page, "partner-dates");
  await page.goto(`${web}/partner`);
  const week = await page.locator("section[aria-labelledby=tables]").innerText();
  check("and the overview shows who is coming", /Asha and Ravi|Ravi and Asha/.test(week), week);
  await page.goto(`${web}/partner/dates`);
  await tables.first().locator("summary", { hasText: "We can't host this" }).click();
  await tables.first().getByLabel(/^Why/).fill("Closed for a private party.");
  await tables.first().getByRole("button", { name: /^Take .* off$/ }).click();
  await page.waitForURL(/done=moved/);
  check("saying they can't host frees the time and tells the pair",
    (await says(page, "offered other times")) &&
      psql(`select status || ' ' || coalesce(slot_id::text, 'none') from public.dates
            where offered_slot_ids is not null and intro_id in (
              select id from public.introductions where a_id = '${one}')`) === "pending_slot none" &&
      psql(`select (cancelled_at is not null)::text from public.venue_slots where id = '${slot}'`) === "true");
  // Another host puts an event at this café.
  const theirs = psql(`insert into public.events (partner_id, city_code, venue_id, title, starts_at,
      ends_at, capacity, submitted_at)
    select '${rivalId}', 'blr', id, 'E2E Board Games', now() + interval '20 days',
      now() + interval '20 days 2 hours', 8, now() from public.venues where name = '${CAFE}'
    returning id`).split("\n")[0];
  await owner.page.goto(`${web}/admin/events`);
  check("a reviewer is told whose place an event is at",
    await says(owner.page, "This place is run by"), theirs);
  psql(`update public.events set approved_at = now() where id = '${theirs}'`);
  const listedMail = psql(`select string_agg(payload ->> 'to_email', ',') from public.notifications
                           where kind = 'cafe_event_listed'`);
  check("the café is mailed when it is listed", listedMail.includes("host@e2e.test"), listedMail);
  await page.goto(`${web}/partner/dates`);
  check("and reads it under Dates",
    (await says(page, "Other hosts' events at your place")) && (await says(page, "E2E Board Games")));
  psql(`delete from public.events where id = '${theirs}';
        delete from public.notifications where kind like 'cafe\_event%'`);

  // A holiday: one form for every time on a day.
  const shut = psql(`with s as (insert into public.venue_slots (venue_id, starts_at)
      select venue_id, now() + interval '12 days' from public.venue_slots where id = '${slot}'
      returning starts_at) select (starts_at at time zone 'Asia/Kolkata')::date from s`);
  await page.goto(`${web}/partner/dates`);
  await page.getByText("Close a day or more").click();
  await page.getByLabel("First day closed").fill(shut);
  await page.getByLabel(/^Why/).first().fill("Closed for the holiday.");
  await page.getByRole("button", { name: "See what these days hold" }).click();
  await page.getByRole("button", { name: "Close these days" }).waitFor();
  check("closing days first says what it takes off, and that it can't be undone",
    (await says(page, "This takes off 1 time")) && (await says(page, "can't undo")) &&
      psql(`select count(*) from public.venue_slots where cancelled_at is null
            and (starts_at at time zone 'Asia/Kolkata')::date = '${shut}'`) !== "0");
  await look(page, "partner-close-days");
  await page.getByRole("button", { name: "Close these days" }).click();
  await page.waitForURL(/closed=1/);
  check("a café closes a whole day at once", await says(page, "1 time is off the list"));

  // ------------------------------------------------------- who can see what
  const rival = await visitor(browser);
  await signInWithLink(rival.page, "both@e2e.test");
  for (const suffix of ["", "/door", "/edit"]) {
    await rival.page.goto(`${web}/partner/events/${eventId}${suffix}`);
    const text = await rival.page.content();
    check(`another host sees nothing at /events/{theirs}${suffix}`,
      (await says(rival.page, "That event doesn't exist.")) &&
        !text.includes(TITLE) && !text.includes("Asha"));
  }
  check("nor their codes' pictures",
    (await rival.page.request.get(`${web}/partner/codes/${referral}/qr`)).status() === 404);

  const support = await visitor(browser);
  await signInWithLink(support.page, "support@e2e.test");
  for (const [url, end] of [["/admin/events", "/admin"], ["/admin/partners", "/admin"], ["/partner", "/no-access"]]) {
    await support.page.goto(`${web}${url}`);
    check(`support staff can't open ${url}`, path(support.page) === end, path(support.page));
  }
  const stranger = await visitor(browser);
  await stranger.page.goto(`${web}/partner/events`);
  check("signed out, the partner pages ask you to sign in", path(stranger.page) === "/login", path(stranger.page));
  check("and so does the QR picture",
    (await stranger.page.request.get(`${web}/partner/codes/${referral}/qr`, { maxRedirects: 0 })).status() === 307);

  await owner.page.goto(partnerUrl);
  await owner.page.getByText("Switch this partner off").click();
  await owner.page.getByRole("button", { name: "Switch off" }).click();
  check("the owner switches the partner off", await says(owner.page, "Switched off."));
  await page.goto(`${web}/partner`);
  check("and their dashboard closes", path(page) === "/no-access", path(page));

  check("the content security policy blocked nothing", blocked.flat().length === 0, blocked.flat());
} finally {
  for (const browser of browsers) await browser.close();
  rmSync(scratch, { recursive: true, force: true });
  psql(`update public.app_config set value = '${siteBefore.replaceAll("'", "''")}'::jsonb
        where key = 'site_url'`);
  clean();
}
finish();
