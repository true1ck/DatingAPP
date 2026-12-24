// The payments page, through a browser: the lists, what needs a person, part of
// a payment refunded, and who may see it. Run with the local stack and the web
// app up: npm run e2e:web
// SHOTS=<folder> also saves screenshots at 360, 768 and 1280 wide.
import { randomUUID } from "node:crypto";
import { chromium } from "playwright";
import {
  check,
  cleanUp,
  createStaff,
  finish,
  look,
  member,
  psql,
  signInWithLink,
  watchPolicy,
  web,
} from "./lib.mjs";

const PHONES = ["919800000081", "919800000082", "919800000083"];
const browser = await chromium.launch();

async function visitor(options = {}) {
  const context = await browser.newContext({ viewport: { width: 1280, height: 900 }, ...options });
  const page = await context.newPage();
  const blocked = options.javaScriptEnabled === false ? [] : await watchPolicy(page);
  return { context, page, blocked };
}

const MINE = `(select id from auth.users where phone in (${PHONES.map((p) => `'${p}'`).join(",")}))`;

function clean() {
  psql(`delete from public.refunds where payment_id in (
          select id from public.payments where razorpay_order_id like 'order_e2eweb_%');
        delete from public.payments where razorpay_order_id like 'order_e2eweb_%';`);
  cleanUp(PHONES);
}

/** A date pass payment made directly: Razorpay has its own check. */
async function payment(phone, name, { amount, status = "captured", problem = null }) {
  const user = await member(phone, `first_name = '${name}', onboarding_state = 'active'`);
  const paid = status !== "created";
  const id = psql(`insert into public.payments (user_id, purpose, amount_paise, status, problem,
      idempotency_key, razorpay_order_id, razorpay_payment_id)
    values ('${user}', 'date_pass', ${amount}, '${status}', ${problem ? `'${problem}'` : "null"},
      '${randomUUID()}', 'order_e2eweb_${name}', ${paid ? `'pay_e2eweb_${name}'` : "null"})
    returning id`).split("\n")[0];
  return { id, user, name };
}

const refunds = (who) =>
  psql(`select coalesce(string_agg(amount_paise || ':' || status, ',' order by created_at), '')
        from public.refunds where payment_id = '${who.id}'`);

const item = (page, name) =>
  page.getByRole("article").filter({ has: page.getByRole("heading", { name: new RegExp(`from ${name}$`) }) });
const menuOf = (page) =>
  page.getByRole("navigation", { name: "Sections" }).getByRole("link").allInnerTexts();

async function lists(page) {
  await page.goto(`${web}/admin/payments`);
  await item(page, "Payer").waitFor();
  const text = await page.getByRole("main").innerText();
  check(
    "each payment says what, who and how it stands",
    text.includes("₹99 from Payer") && text.includes("₹199 from Halved") &&
      text.includes("order_e2eweb_Payer") && text.includes("pay_e2eweb_Halved"),
    text,
  );
  const halved = await item(page, "Halved").innerText();
  check(
    "with its refunds and what is left",
    halved.includes("₹99 refund") && halved.includes("Returned") && halved.includes("Didn't go through"),
    halved,
  );
  check("the page says the pass is off", text.includes("switched off"), text);
  await look(page, "payments");

  await page.getByLabel("Find a payment").fill("order_e2eweb_Halved");
  await page.getByRole("button", { name: "Search" }).click();
  const found = page.getByRole("region", { name: "Found payments" });
  await found.waitFor();
  const hits = await found.innerText();
  check(
    "a payment is found by its order id, which never reaches the address",
    hits.includes("₹199 from Halved") && !hits.includes("from Payer") && !page.url().includes("order_"),
    [hits, page.url()],
  );
  check(
    "what was found stands alone, without the full list under it",
    (await page.getByRole("article").count()) === 1,
    await page.getByRole("article").allInnerTexts(),
  );
  await page.getByRole("button", { name: "Show all payments" }).click();

  await page.getByRole("link", { name: "Needs attention", exact: true }).click();
  await page.waitForURL(/show=problem/);
  await item(page, "Mismatch").waitFor();
  const shown = await page.getByRole("article").allInnerTexts();
  check(
    "what needs a person can be seen alone",
    shown.some((t) => t.includes("Halved")) && !shown.some((t) => t.includes("from Payer")),
    shown,
  );
  const wrong = await item(page, "Mismatch").innerText();
  check(
    "a mismatched amount says where to sort it out, and can't be refunded here",
    wrong.includes("Check it in Razorpay") && !wrong.includes("Refund this payment"),
    wrong,
  );
}

async function refund(page, who, supportId) {
  await page.goto(`${web}/admin/payments?show=captured`);
  const mine = item(page, who.name);
  await mine.getByText("Refund this payment").click();
  const amount = mine.getByLabel("Amount in rupees");
  await amount.fill("500");
  await mine.getByLabel("Why").fill("Café was closed when they got there.");
  await mine.getByRole("button", { name: "Refund", exact: true }).click();
  const alert = mine.getByRole("alert");
  await alert.waitFor();
  check("more than was paid is refused", /more than is left/.test(await alert.innerText()), await alert.innerText());
  check("and nothing is queued", refunds(who) === "", refunds(who));

  await amount.fill("40");
  await mine.getByRole("button", { name: "Refund", exact: true }).click();
  await page.waitForURL(/show=captured&done=refunded/);
  const notice = await page.getByRole("status").filter({ hasText: "Refund queued" }).count();
  check("support staff refund part of it, staying on their list", notice === 1, page.url());
  check("it is queued", refunds(who) === "4000:pending", refunds(who));
  const by = psql(`select created_by || ':' || note from public.refunds where payment_id = '${who.id}'`);
  check("with who and why", by === `${supportId}:Café was closed when they got there.`, by);
  await mine.getByText("Refund this payment").click();
  check("the form offers what is left", (await amount.inputValue()) === "59", await amount.inputValue());
}

async function withoutScripts(context, who) {
  const plain = await visitor({ javaScriptEnabled: false });
  await plain.context.addCookies(await context.cookies());
  await plain.page.goto(`${web}/admin/payments`);
  const mine = item(plain.page, who.name);
  await mine.getByText("Refund this payment").click();
  await mine.getByLabel("Amount in rupees").fill("9");
  await mine.getByLabel("Why").fill("Rounding it up for them.");
  await mine.getByRole("button", { name: "Refund", exact: true }).click();
  await plain.page.waitForURL(/done=refunded/);
  check("a refund works without scripts", refunds(who) === "4000:pending,900:pending", refunds(who));
  await plain.context.close();
}

async function others() {
  for (const [email, label] of [["matcher@e2e.test", "a reviewer"], ["safety@e2e.test", "safety staff"]]) {
    const { context, page } = await visitor();
    await signInWithLink(page, email);
    check(`${label} has no payments page`, !(await menuOf(page)).includes("Payments"), await menuOf(page));
    await page.goto(`${web}/admin/payments`);
    const url = new URL(page.url());
    check(`${label} is turned away`, url.pathname === "/admin" && url.searchParams.has("denied"), url.href);
    await context.close();
  }
  const { context, page } = await visitor();
  await signInWithLink(page, "owner@e2e.test");
  const alert = page.getByRole("listitem").filter({ hasText: "A payment alert from the browser tests." });
  await alert.getByRole("link", { name: "Open payments" }).click();
  await page.waitForURL(/payments\?show=problem/);
  check("an alert about a payment opens the list", true);
  await context.close();
}

try {
  clean();
  const supportId = await createStaff("support@e2e.test", "support");
  await createStaff("matcher@e2e.test", "reviewer");
  await createStaff("safety@e2e.test", "safety");
  await createStaff("owner@e2e.test", "owner");
  const payer = await payment(PHONES[0], "Payer", { amount: 9900 });
  await payment(PHONES[1], "Mismatch", { amount: 9900, status: "created", problem: "amount_mismatch" });
  const halved = await payment(PHONES[2], "Halved", { amount: 19900 });
  psql(`insert into public.refunds (payment_id, amount_paise, reason, status)
          values ('${halved.id}', 9900, 'support', 'processed');
        update public.payments set status = 'partially_refunded' where id = '${halved.id}';
        insert into public.refunds (payment_id, amount_paise, reason, status)
          values ('${halved.id}', 100, 'support', 'failed');
        insert into public.ops_alerts (kind, severity, dedupe_key, text, context)
          values ('payment_amount_mismatch', 'warn', 'e2e-web-payment', 'A payment alert from the browser tests.',
            jsonb_build_object('payment_id', '${payer.id}'))`);

  const { context, page, blocked } = await visitor();
  await signInWithLink(page, "support@e2e.test");
  check("support staff have the payments page", (await menuOf(page)).includes("Payments"), await menuOf(page));
  await lists(page);
  await refund(page, payer, supportId);
  await withoutScripts(context, payer);
  await others();
  check("payments: nothing blocked by the script policy", blocked.length === 0, blocked);
  await context.close();
} finally {
  await browser.close();
  clean();
}
finish();
