// The visitor's address, passed on with calls this server makes to the API, so
// that the limits kept per address (wrong codes, sign-in mails) count each
// visitor and not this server, which everyone would otherwise share.
import { isIP } from "node:net";

const HEADER = "x-mila-client-ip";

/**
 * Headers to add to a call made for one request. `incoming` is what reached this
 * server. The address is passed on only on a `mila` install, where every request
 * comes through the proxy and the proxy overwrites this header (deploy/caddy).
 * Anywhere else a browser could have written it, so nothing is passed on.
 */
export function visitorHeaders(
  incoming: { get(name: string): string | null },
  onHost: boolean,
): Record<string, string> {
  if (!onHost) return {};
  const address = incoming.get(HEADER)?.trim() ?? "";
  return isIP(address) ? { [HEADER]: address } : {};
}
