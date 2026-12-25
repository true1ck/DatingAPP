"use server";

// Owners only. The database checks every value again and records who changed
// what, with the value before and after.

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import type { SettingState } from "@/components/setting-form";
import {
  configError,
  hostManaged,
  parseSetting,
  settingWarning,
  shareFrom,
  shownValue,
  specFor,
  type AdminConfig,
  type Area,
  type Inputs,
  type Travel,
} from "@/lib/admin/config";
import { hostFacts } from "@/lib/admin/host";
import { poolWarning, type CityPool } from "@/lib/admin/cities";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { ownerOnly } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

const field = (data: FormData, name: string) => String(data.get(name) ?? "").trim();

type Failure = { code?: string; message: string; details?: string };

/** For a refused value the database says what it has to look like. */
function refusal(error: Failure): string {
  const code = rpcCode(error);
  return code === "invalid_value" && error.details ? error.details : configError(code)!;
}

function done(notice: string, path = "/admin/config"): never {
  revalidatePath("/admin/config", "layout");
  redirect(`${path}${path.includes("?") ? "&" : "?"}done=${notice}`);
}

export async function changeSetting(_: SettingState, data: FormData): Promise<SettingState> {
  await requireStaff(ownerOnly);
  const key = field(data, "key");
  const spec = specFor(key);
  const typed: Inputs = {};
  for (const name of new Set(data.keys())) typed[name] = data.getAll(name).map(String);
  const managed = hostManaged(key, hostFacts());
  if (managed) return { error: `This is set on the host. ${managed}`, typed };
  // A group of ticks with none ticked sends nothing at all.
  if (spec.kind === "genders") typed.value ??= [];

  const read = parseSetting(spec, (name) => data.getAll(name).map(String));
  if (!read.ok) return { error: read.error, field: read.field, typed };

  const supabase = await createClient();
  const listed = await supabase.rpc("admin_config");
  if (listed.error) return { error: refusal(listed.error), typed };
  const saved = (listed.data as unknown as AdminConfig).config;
  const now = saved.find((c) => c.key === key);
  if (!now) return { error: configError("unknown_key")!, typed };

  const value = JSON.stringify(read.value);
  if (value === JSON.stringify(now.value)) return { error: configError("nothing_changed")!, typed };
  // What saving would say is said before there is anything to save.
  const checked = await supabase.rpc("admin_config_check", { key, value: read.value });
  if (checked.error) return { error: refusal(checked.error), typed };
  if (checked.data) return { error: checked.data, typed };
  // Only what was shown is saved: anything typed since gets shown first.
  if (field(data, "confirm") !== "yes" || field(data, "previewed") !== value) {
    return {
      typed,
      preview: {
        before: shownValue(key, now.value),
        after: shownValue(key, read.value),
        value,
        warning: settingWarning(key, now.value, read.value, Object.fromEntries(saved.map((c) => [c.key, c.value]))),
      },
    };
  }
  const { error } = await supabase.rpc("admin_config_set", {
    key,
    value: read.value,
  });
  if (error) return { error: refusal(error), typed };
  done("saved");
}

export async function setFlag(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(ownerOnly);
  const city = field(data, "city");
  const to = field(data, "enabled");
  if (!city && to === "default") return { error: "Choose on or off.", fields: ["enabled"] };
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_flag_set", {
    key: field(data, "key"),
    // The database reads an empty city as "everywhere" and null as "follow it".
    city_code: city,
    enabled: (to === "default" ? null : to === "on") as boolean,
  });
  if (error) return { error: refusal(error) };
  done("flag");
}

export async function setCity(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(ownerOnly);
  const share = shareFrom(field(data, "max_male_share"));
  if (share === null) {
    return { error: "Give the share of men from 0 to 100.", fields: ["max_male_share"] };
  }
  const supabase = await createClient();
  const open = data.get("is_open") === "yes";
  const weekly = data.get("weekly_matching_open") === "yes";
  // Switching matching on is said with the numbers first. A closed city is
  // refused by the database below.
  if (open && weekly && data.get("confirm_pool") !== "yes") {
    const counted = await supabase.rpc("admin_city_pool", { city_code: field(data, "city_code") });
    if (counted.error) return { error: refusal(counted.error) };
    const pool = counted.data as unknown as CityPool;
    if (!pool.weekly_matching_open) {
      return {
        error: poolWarning(pool),
        confirm: { name: "confirm_pool", label: "Switch weekly introductions on" },
      };
    }
  }
  const { error } = await supabase.rpc("admin_city_set", {
    city_code: field(data, "city_code"),
    is_open: open,
    weekly_matching_open: weekly,
    require_pair_review: data.get("require_pair_review") === "yes",
    max_male_share: share,
  });
  if (error) return { error: refusal(error) };
  done("city");
}

export async function saveArea(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(ownerOnly);
  const city = field(data, "city_code");
  const areaId = field(data, "area_id");
  const lat = Number(field(data, "lat"));
  const lng = Number(field(data, "lng"));
  if (!field(data, "lat") || !field(data, "lng") || !Number.isFinite(lat) || !Number.isFinite(lng)) {
    return { error: "Give the latitude and longitude as numbers.", fields: ["lat", "lng"] };
  }
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_area_save", {
    city_code: city,
    name: field(data, "name"),
    lat,
    lng,
    ...(isUuid(areaId) ? { area_id: areaId } : {}),
  });
  if (error) return { error: refusal(error) };
  done("area", `/admin/config/areas?city=${encodeURIComponent(city)}`);
}

export async function saveTravel(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(ownerOnly);
  const city = field(data, "city_code");
  const from = field(data, "from");
  if (!isUuid(from)) return { error: configError("invalid_value")! };
  const supabase = await createClient();
  const listed = await supabase.rpc("admin_areas", { city_code: city });
  if (listed.error) return { error: refusal(listed.error) };
  const { areas, travel } = listed.data as unknown as { areas: Area[]; travel: Travel[] };
  const bothWays = data.get("both_ways") === "yes";

  const times: { from_area_id: string; to_area_id: string; minutes: number; both_ways: boolean }[] =
    [];
  for (const area of areas) {
    const name = `to_${area.area_id}`;
    const raw = field(data, name);
    if (!raw) continue;
    const minutes = Number(raw);
    if (!/^\d{1,3}$/.test(raw) || minutes > 300) {
      return { error: `${area.name}: whole minutes, 0 to 300.`, fields: [name] };
    }
    const was = travel.find((t) => t.from_area_id === from && t.to_area_id === area.area_id);
    if (was?.minutes === minutes) continue;
    times.push({ from_area_id: from, to_area_id: area.area_id, minutes, both_ways: bothWays });
  }
  if (times.length === 0) return { error: configError("nothing_changed")! };
  const { error } = await supabase.rpc("admin_travel_set", { times });
  if (error) return { error: refusal(error) };
  done("travel", `/admin/config/areas?city=${encodeURIComponent(city)}&from=${from}`);
}
