// Phone sign-in through the real auth server, the SMS hook and the first
// onboarding calls. Run with the local stack up: npm run e2e:phone
import { randomInt } from "node:crypto";
import { check, finish, noticeVersion, psql, sleep, smsCode, stackEnv, startFakes } from "./lib.mjs";

const env = stackEnv();
await startFakes();
const digits = `9198${String(randomInt(1e8)).padStart(8, "0")}`;
const phone = `+${digits}`;

async function call(path, { token, method = "POST", body = {} } = {}) {
  const response = await fetch(`${env.API_URL}${path}`, {
    method,
    headers: {
      apikey: env.PUBLISHABLE_KEY,
      "content-type": "application/json",
      ...(token ? { authorization: `Bearer ${token}` } : {}),
    },
    body: JSON.stringify(body),
  });
  const text = await response.text();
  return { status: response.status, body: text ? JSON.parse(text) : null };
}

const cityWasOpen = psql("select is_open from public.cities where code = 'blr'") === "t";
try {
  psql("update public.cities set is_open = true where code = 'blr'");

  const requested = await call("/auth/v1/otp", { body: { phone } });
  check("a code is requested through the SMS hook", requested.status === 200, requested.body);

  const verified = await call("/auth/v1/verify", {
    body: { type: "sms", phone, token: await smsCode(phone) },
  });
  const token = verified.body?.access_token;
  check("the code signs the member in", !!token, verified.body);

  const rpc = (name, body) => call(`/rest/v1/rpc/${name}`, { token, body });
  const route = async () => (await rpc("get_onboarding")).body?.next_route;

  check("consent comes first", (await route()) === "/consent", await route());
  const early = await rpc("join_waitlist", { city_code: "blr", gender: "woman" });
  check("nothing is collected before consent", early.body?.message === "consent_required", early.body);
  const consent = await rpc("accept_consents", {
    notice_version: noticeVersion(),
    purposes: ["core_service"],
  });
  check("consent is recorded", consent.status === 204, consent.body);
  check("then a code or the waitlist", (await route()) === "/join", await route());
  const joined = await rpc("join_waitlist", { city_code: "blr", gender: "woman" });
  check("a woman is admitted at once", joined.body?.admitted === true, joined.body);
  check("next is verification", (await route()) === "/onboarding/verify", await route());

  const anonymous = await call("/rest/v1/rpc/get_onboarding");
  check("member calls need a session", anonymous.status === 401, anonymous.body);

  // Number changes are refused before any SMS is sent.
  await sleep(31_000); // auth.sms.max_frequency
  const other = `+9198${String(randomInt(1e8)).padStart(8, "0")}`;
  const change = await call("/auth/v1/user", { token, method: "PUT", body: { phone: other } });
  check("a confirmed number cannot be changed", change.status >= 400, change.body);
  const onFile = psql(`select count(*) from auth.users where phone = '${digits}'`);
  check("the number on file is unchanged", onFile === "1", onFile);
} finally {
  psql(`delete from public.waitlist where phone_e164 = '${phone}';
        delete from auth.users where phone = '${digits}';
        update public.cities set is_open = ${cityWasOpen} where code = 'blr';`);
}
finish();
