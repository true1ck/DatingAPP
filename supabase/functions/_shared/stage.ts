// Which stage this is, and when a vendor may be stood in for. One rule, shared
// with public.is_production() in SQL: a server that doesn't say it is local or
// ci is production, and gets no stand-ins.
//
// A stand-in is a small server in tools/fakes that the normal code calls in
// place of the vendor. There is no other branch for development.

export type Env = (name: string) => string | undefined;
export const processEnv: Env = (name) => Deno.env.get(name);

export type StandIn =
  | "sms"
  | "verification"
  | "payments"
  | "push"
  | "email"
  | "ai"
  | "faces"
  | "maps";

export function isProduction(env: Env = processEnv): boolean {
  return !["local", "ci"].includes(env("MILA_ENV") ?? "");
}

export function standIn(name: StandIn, env: Env = processEnv): boolean {
  return !isProduction(env) && env("ALLOW_STAND_INS") === "yes" &&
    env(`STAND_IN_${name.toUpperCase()}`) === "yes";
}

/**
 * The base URL for a vendor: its real one unless `variable` names another, and
 * another is refused unless that vendor's stand-in is switched on.
 */
export function vendorUrl(
  name: StandIn,
  variable: string,
  real: string,
  env: Env = processEnv,
): string {
  const url = (env(variable) || real).replace(/\/+$/, "");
  if (url !== real && !standIn(name, env)) {
    throw new Error(`${variable} may only point elsewhere while stand-ins are switched on`);
  }
  return url;
}
