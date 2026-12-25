// What anyone may ask without signing in (docs/api.md, sections 2 and 12).
import { cache } from "react";
import type { DataHandling } from "@/lib/data-handling";
import { createAnonymousClient } from "@/lib/supabase/anonymous";

type Contact = { name: string; email: string };

export type PublicConfig = {
  store_url: { ios: string | null; android: string | null };
  min_join_age: number;
  consent_notice_version: string;
  notice_words_version: string;
  /** `YYYY-MM-DD`, India time: when the notice's text last changed. */
  notice_changed_on: string;
  data_handling: DataHandling;
  drop_weekday: number;
  drop_time: string;
  intro_window_hours: number;
  date_pass: { enabled: boolean; price_paise: number };
  date_pass_free_genders: string[];
  support_email: string;
  privacy_contact: Contact;
  grievance_officer: Contact;
  emergency_number: string;
  safety_phone: string | null;
};

/** Null when the database can't be reached: legal pages must still show. */
export const getPublicConfig = cache(async (): Promise<PublicConfig | null> => {
  const { data, error } = await createAnonymousClient().rpc("get_public_config");
  if (error) {
    console.error("get_public_config failed", { code: error.code });
    return null;
  }
  return data as unknown as PublicConfig;
});

/** Cities where people can join now; null when the database can't be reached. */
export const getOpenCities = cache(async (): Promise<string[] | null> => {
  const { data, error } = await createAnonymousClient()
    .from("cities")
    .select("name")
    .eq("is_open", true)
    .order("name");
  if (error) {
    console.error("cities failed", { code: error.code });
    return null;
  }
  return data.map((c) => c.name);
});

export async function getCityName(code: string): Promise<string | null> {
  const { data } = await createAnonymousClient()
    .from("cities")
    .select("name")
    .eq("code", code)
    .maybeSingle();
  return data?.name ?? null;
}
