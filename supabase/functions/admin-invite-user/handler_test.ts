import { assertEquals, assertRejects } from "@std/assert";
import { AppError } from "../_shared/http.ts";
import { type Account, invite, type InviteDeps } from "./handler.ts";

const PARTNER = "22222222-2222-4222-8222-222222222222";

function fake(account: Account | null = null, over: Partial<InviteDeps> = {}) {
  const calls: unknown[] = [];
  const mails: string[] = [];
  const deps: InviteDeps = {
    account: () => Promise.resolve(account),
    invite: (email) => {
      calls.push(["invite", email]);
      return Promise.resolve();
    },
    createAccount: () => {
      calls.push(["create"]);
      return Promise.resolve("new-id");
    },
    grant: (userId, access) => {
      calls.push(["grant", userId, access.kind, access.role, access.partnerId]);
      return Promise.resolve("granted");
    },
    token: () => Promise.resolve("abc123"),
    siteUrl: () => Promise.resolve("https://mila.example/"),
    partnerName: () => Promise.resolve("Kaapi Club"),
    supportEmail: () => Promise.resolve("help@mila.example"),
    noteResend: (userId) => {
      calls.push(["resend", userId]);
      return Promise.resolve();
    },
    mail: (_to, _subject, text) => {
      mails.push(text);
      return Promise.resolve();
    },
    ...over,
  };
  return { deps, calls, mails };
}

const staff = { email: " New@Work.example ", kind: "staff", role: "safety" };
const code = async (run: Promise<unknown>) => (await assertRejects(() => run, AppError)).code;

Deno.test("invited, created, given the role, then sent a link, in that order", async () => {
  const t = fake();
  assertEquals(await invite(staff, t.deps), { invited: true });
  assertEquals(t.calls, [
    ["invite", "new@work.example"],
    ["create"],
    ["grant", "new-id", "staff", "safety", null],
  ]);
  assertEquals(
    t.mails[0].includes("https://mila.example/auth/confirm?token_hash=abc123&type=magiclink"),
    true,
  );
});

Deno.test("without mail, or when it fails, the owner gets the link to hand over", async () => {
  const link = "https://mila.example/auth/confirm?token_hash=abc123&type=magiclink";
  const partner = { email: "cafe@work.example", kind: "partner", partner_id: PARTNER };
  const none = fake(null, { mail: undefined });
  assertEquals(await invite(partner, none.deps), { invited: true, link });
  assertEquals(none.calls[2], ["grant", "new-id", "partner", null, PARTNER]);
  const broken = fake(null, { mail: () => Promise.reject(new Error("500")) });
  assertEquals(await invite(partner, broken.deps), { invited: true, link });
});

Deno.test("bad input and members' addresses are refused before anything changes", async () => {
  for (
    const [body, account, expected] of [
      [{ ...staff, email: "nobody" }, null, "invalid_email"],
      [{ ...staff, role: "admin" }, null, "invalid_request"],
      [{ email: "a@b.co", kind: "partner", partner_id: "x" }, null, "invalid_request"],
      [staff, { id: "m", has_phone: true, signed_in: true }, "already_member"],
    ] as const
  ) {
    const t = fake(account);
    assertEquals(await code(invite(body, t.deps)), expected);
    assertEquals(t.calls, []);
  }
  const unset = fake(null, { siteUrl: () => Promise.resolve("") });
  assertEquals(await code(invite(staff, unset.deps)), "site_url_missing");
});

Deno.test("a link is sent again only to someone who never signed in", async () => {
  const already = { grant: () => Promise.resolve("already" as const) };
  const never = fake({ id: "s", has_phone: false, signed_in: false }, already);
  assertEquals(await invite(staff, never.deps), { invited: true });
  const used = fake({ id: "s", has_phone: false, signed_in: true }, already);
  assertEquals(await code(invite(staff, used.deps)), "already_member");
});

Deno.test("an address on one partner's pages is not given a link for another's", async () => {
  const theirs = {
    id: "p",
    has_phone: false,
    signed_in: false,
    partner_id: "33333333-3333-4333-8333-333333333333",
  };
  const body = { email: "cafe@work.example", kind: "partner", partner_id: PARTNER };
  const t = fake(theirs, { token: () => Promise.reject(new Error("no link may be made")) });
  assertEquals(await code(invite({ ...body, resend: true }, t.deps)), "other_partner");
  assertEquals(t.calls, []);
  assertEquals(t.mails, []);
});

Deno.test("a partner's user who has signed in gets a new link when asked for", async () => {
  const theirs = { id: "p", has_phone: false, signed_in: true, partner_id: PARTNER };
  const body = { email: "cafe@work.example", kind: "partner", partner_id: PARTNER };
  const already = { grant: () => Promise.resolve("already" as const) };
  assertEquals(await code(invite(body, fake(theirs, already).deps)), "already_member");
  const t = fake(theirs, already);
  assertEquals(await invite({ ...body, resend: true }, t.deps), { invited: true });
  assertEquals(t.calls.at(-1), ["resend", "p"]);
  assertEquals(t.mails[0].startsWith("Here is a new link"), true);
  // Staff links are not resent this way.
  const colleague = fake({ id: "s", has_phone: false, signed_in: true }, already);
  assertEquals(await code(invite({ ...staff, resend: true }, colleague.deps)), "already_member");
});

Deno.test("a cafe's invitation says who wrote, about which cafe, and what to do", async () => {
  const subjects: string[] = [];
  const texts: string[] = [];
  const t = fake(null, {
    mail: (_to, subject, text) => {
      subjects.push(subject);
      texts.push(text);
      return Promise.resolve();
    },
  });
  await invite({ email: "cafe@work.example", kind: "partner", partner_id: PARTNER }, t.deps);
  assertEquals(subjects, ["Your sign-in link for Kaapi Club on Mila"]);
  for (
    const part of [
      "The Mila team",
      "partner pages for Kaapi Club",
      "dating app",
      "within an hour",
      "https://mila.example/login",
      "help@mila.example",
    ]
  ) {
    assertEquals(texts[0].includes(part), true, part);
  }
});
