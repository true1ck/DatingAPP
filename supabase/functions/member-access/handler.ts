// Carries a ban or unban through to the sign-in service. The database has
// already closed the member's data; this stops them signing in again and, for a
// ban, blocks the phone number. Also erases an account that a staff check found
// to be under age. Safe to repeat.
import { json } from "../_shared/http.ts";

export interface Change {
  id: string;
  user_id: string;
  action: "ban" | "unban" | "erase_underage";
  phone: string | null;
}

export interface MemberAccessDeps {
  claim(): Promise<Change[]>;
  /** Throws if Auth didn't take it. An account that is gone counts as done. */
  setBanned(userId: string, banned: boolean): Promise<void>;
  /** The same HMAC that auth-send-sms looks up before sending a code. */
  hashPhone(phone: string): Promise<string>;
  /** Refuses the number for 90 days and removes the account and its files. */
  eraseUnderage(userId: string): Promise<void>;
  record(id: string, ok: boolean, phoneHash: string | null, error: string | null): Promise<void>;
}

export async function handleMemberAccess(deps: MemberAccessDeps): Promise<Response> {
  const changes = await deps.claim();
  let done = 0;
  // One at a time: a later change for the same member must land last.
  for (const change of changes) {
    try {
      let hash: string | null = null;
      if (change.action === "erase_underage") {
        await deps.eraseUnderage(change.user_id);
      } else {
        await deps.setBanned(change.user_id, change.action === "ban");
        hash = change.phone ? await deps.hashPhone(change.phone) : null;
      }
      await deps.record(change.id, true, hash, null);
      done++;
    } catch (error) {
      const message = error instanceof Error ? error.message : "unknown";
      console.error("access_change_failed", change.action, message);
      await deps.record(change.id, false, null, message);
    }
  }
  return json({ claimed: changes.length, done });
}
