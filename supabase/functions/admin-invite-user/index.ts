// POST /functions/v1/admin-invite-user {email, kind, role?, partner_id?, resend?}
// Owners only, with their second factor when it is required.
import { fromPostgres, requireStaff, serviceClient } from "../_shared/db.ts";
import { endpoint, json, readJson } from "../_shared/http.ts";
import { resendBaseUrl, sendViaResend } from "../_shared/resend.ts";
import { type Account, invite } from "./handler.ts";

const db = serviceClient();
const apiKey = Deno.env.get("RESEND_API_KEY");
const from = Deno.env.get("EMAIL_FROM");

async function rpc<T>(name: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await db.rpc(name, args);
  if (error) throw fromPostgres(error);
  return data as T;
}

Deno.serve(endpoint(async (req) => {
  const owner = await requireStaff(req, db, ["owner"]);
  return json(
    await invite(await readJson(req), {
      account: (email) => rpc<Account | null>("account_by_email", { p_email: email }),
      invite: (email) => rpc("invite_email", { p_email: email, p_by: owner }),
      async createAccount(email) {
        const { data, error } = await db.auth.admin.createUser({ email, email_confirm: true });
        if (error) throw new Error(`auth: ${error.message}`);
        return data.user.id;
      },
      grant: (userId, access) =>
        rpc("grant_access", {
          p_user_id: userId,
          p_kind: access.kind,
          p_role: access.role,
          p_partner_id: access.partnerId,
          p_by: owner,
        }),
      async token(email) {
        const { data, error } = await db.auth.admin.generateLink({ type: "magiclink", email });
        if (error) throw new Error(`auth: ${error.message}`);
        return data.properties.hashed_token;
      },
      async siteUrl() {
        const { data, error } = await db.from("app_config").select("value")
          .eq("key", "site_url").maybeSingle();
        if (error) throw fromPostgres(error);
        return typeof data?.value === "string" ? data.value : "";
      },
      async partnerName(partnerId) {
        const { data, error } = await db.from("partners").select("name")
          .eq("id", partnerId).maybeSingle();
        if (error) throw fromPostgres(error);
        return data?.name ?? null;
      },
      async supportEmail() {
        const { data, error } = await db.from("app_config").select("value")
          .eq("key", "support_email").maybeSingle();
        if (error) throw fromPostgres(error);
        return typeof data?.value === "string" ? data.value : "";
      },
      noteResend: (userId) => rpc("note_sign_in_link", { p_user_id: userId, p_by: owner }),
      mail: apiKey && from
        ? (to, subject, text) =>
          sendViaResend({ apiKey, from, baseUrl: resendBaseUrl() }, { to: [to], subject, text })
        : undefined,
    }),
  );
}));
