import { headers } from "next/headers";
import { cache } from "react";
import { visitorHeaders } from "@/lib/client-ip";
import { BAD_CODE_ERRORS, normalizeCode, type CodeAnswer, type CodeKind } from "@/lib/codes";
import { onMilaHost } from "@/lib/env";
import { createAnonymousClient } from "@/lib/supabase/anonymous";

// Every answer takes at least this long, so timing doesn't tell codes apart.
const FLOOR_MS = 300;

async function ask(raw: string): Promise<CodeAnswer> {
  const code = normalizeCode(raw);
  if (!code) return { state: "invalid" };
  // Wrong codes are counted per address: the visitor's, not this server's.
  const client = createAnonymousClient(visitorHeaders(await headers(), onMilaHost()));
  const { data, error } = await client.rpc("check_code", { code });
  if (error) {
    if (BAD_CODE_ERRORS.includes(error.message)) return { state: "invalid" };
    console.error("check_code failed", { code: error.code });
    return { state: "unavailable" };
  }
  const found = data as unknown as {
    kind: CodeKind;
    city_code: string;
    host?: string;
    event?: { title: string; starts_at: string; venue?: string; area?: string };
  };
  const { event } = found;
  return {
    state: "valid",
    kind: found.kind,
    cityCode: found.city_code,
    host: found.host,
    event: event && {
      title: event.title,
      startsAt: event.starts_at,
      venue: event.venue,
      area: event.area,
    },
  };
}

/** Asked once a request: the page and its link preview share the answer. */
export const lookUpCode = cache(async (raw: string): Promise<CodeAnswer> => {
  const [answer] = await Promise.all([
    ask(raw),
    new Promise((resolve) => setTimeout(resolve, FLOOR_MS)),
  ]);
  return answer;
});
