// The SMS vendors behind one shape. One is chosen; there is no automatic switch
// to the other, which would send people the same text twice.
//   SMS_PROVIDER=msg91 (default)  MSG91_AUTH_KEY, MSG91_OTP_TEMPLATE_ID, MSG91_OTP_VAR
//   SMS_PROVIDER=twilio           TWILIO_ACCOUNT_SID, TWILIO_AUTH_TOKEN,
//                                 TWILIO_MESSAGING_SERVICE_SID
//
// NOT YET TRIED against a live account of either.
import { msg91BaseUrl, sendFlowViaMsg91, sendOtpViaMsg91 } from "./msg91.ts";
import { type Env, processEnv, vendorUrl } from "./stage.ts";

export interface SmsMessage {
  /** The template registered for it, if the vendor needs one. */
  templateId: string | null;
  variables: Record<string, string>;
  text: string;
}

export interface SmsSender {
  name: "msg91" | "twilio";
  /** True when a message can't be sent without a registered template id. */
  needsTemplate: boolean;
  code(phone: string, otp: string): Promise<void>;
  send(phone: string, message: SmsMessage): Promise<void>;
}

export const twilioBaseUrl = (env: Env = processEnv): string =>
  vendorUrl("sms", "TWILIO_BASE_URL", "https://api.twilio.com", env);

function msg91(env: Env, fetchFn: typeof fetch): SmsSender | null {
  const authKey = env("MSG91_AUTH_KEY");
  if (!authKey) return null;
  return {
    name: "msg91",
    needsTemplate: true,
    async code(phone, otp) {
      const templateId = env("MSG91_OTP_TEMPLATE_ID");
      if (!templateId) throw new Error("MSG91_OTP_TEMPLATE_ID is not set");
      await sendOtpViaMsg91(
        {
          baseUrl: msg91BaseUrl(env),
          authKey,
          templateId,
          otpVar: env("MSG91_OTP_VAR") || "otp",
        },
        phone,
        otp,
        fetchFn,
      );
    },
    async send(phone, message) {
      if (!message.templateId) throw new Error("no template");
      await sendFlowViaMsg91(
        { baseUrl: msg91BaseUrl(env), authKey, templateId: message.templateId },
        phone,
        message.variables,
        fetchFn,
      );
    },
  };
}

function twilio(env: Env, fetchFn: typeof fetch): SmsSender | null {
  const sid = env("TWILIO_ACCOUNT_SID");
  const token = env("TWILIO_AUTH_TOKEN");
  const service = env("TWILIO_MESSAGING_SERVICE_SID");
  if (!sid || !token || !service) return null;
  const post = async (to: string, body: string) => {
    const response = await fetchFn(
      `${twilioBaseUrl(env)}/2010-04-01/Accounts/${encodeURIComponent(sid)}/Messages.json`,
      {
        method: "POST",
        headers: {
          authorization: `Basic ${btoa(`${sid}:${token}`)}`,
          "content-type": "application/x-www-form-urlencoded",
        },
        body: new URLSearchParams({ To: to, Body: body, MessagingServiceSid: service }),
        signal: AbortSignal.timeout(4000),
      },
    );
    const answer = await response.json().catch(() => null);
    if (!response.ok) {
      // Twilio's error code is safe to log; its message can quote the number.
      throw new Error(`twilio send failed: ${response.status} ${answer?.code ?? ""}`);
    }
  };
  return {
    name: "twilio",
    needsTemplate: false,
    code: (phone, otp) =>
      post(
        phone,
        `${otp} is your Mila sign-in code. It expires in 10 minutes. Do not share it. -Mila`,
      ),
    send: (phone, message) => post(phone, message.text),
  };
}

/** The chosen vendor, or null when it isn't configured. */
export function smsSender(
  env: Env = processEnv,
  fetchFn: typeof fetch = fetch,
): SmsSender | null {
  const name = env("SMS_PROVIDER") || "msg91";
  if (name === "msg91") return msg91(env, fetchFn);
  if (name === "twilio") return twilio(env, fetchFn);
  console.error("unknown SMS_PROVIDER");
  return null;
}
