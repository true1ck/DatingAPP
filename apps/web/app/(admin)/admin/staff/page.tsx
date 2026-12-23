import type { Metadata } from "next";
import Link from "next/link";
import { ActionForm } from "@/components/action-form";
import { Badge } from "@/components/badge";
import { button, input, textLink } from "@/components/button";
import { InviteForm } from "@/components/invite-form";
import { ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { SubmitButton } from "@/components/submit-button";
import { roleLabel, staffError, staffNotice, staffRoles, type StaffMember } from "@/lib/admin/staff";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { formatDate, formatDateTime } from "@/lib/format";
import { ownerOnly } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";
import { inviteStaff, revokeRole } from "./actions";

export const metadata: Metadata = { title: "Staff" };

const heading = "border-b border-ink pb-1 font-serif text-[28px] leading-tight";

export default async function StaffPage({ searchParams }: PageProps<"/admin/staff">) {
  const viewer = await requireStaff(ownerOnly);
  const { done } = await searchParams;
  const supabase = await createClient();
  const [listed, level] = await Promise.all([
    supabase.rpc("admin_staff"),
    supabase.auth.mfa.getAuthenticatorAssuranceLevel(),
  ]);
  if (listed.error) return <ErrorNotice>{staffError(rpcCode(listed.error))}</ErrorNotice>;
  const staff = listed.data as unknown as StaffMember[];
  // Staff calls work at aal1 only while the server doesn't ask for the second
  // step. With aal2 there is no way to tell from here.
  const optional = level.data?.currentLevel === "aal1";
  const notice = staffNotice(done);

  return (
    <div className="space-y-8">
      <PageHead context="Who can use this tool" title="Staff" />
      {notice ? <Notice>{notice}</Notice> : null}

      {optional ? (
        <p className="max-w-prose border-y border-t-danger border-b-hairline py-3 text-sm">
          This server doesn&apos;t require a second step at sign-in (staff_mfa_required is off), so
          anyone who gets hold of a staff member&apos;s email link can sign in as them.{" "}
          <Link href="/admin/mfa" className={textLink}>
            Set up your own authenticator
          </Link>
          .
        </p>
      ) : (
        <p className="max-w-prose text-sm text-ink2">
          Whether sign-in needs a second step is a server setting (staff_mfa_required). Where it is
          on, someone without an authenticator sets one up the first time they sign in.
        </p>
      )}

      <section aria-labelledby="people" className="space-y-3">
        <h2 id="people" className={heading}>
          People
        </h2>
        <table className="table text-sm">
          <thead>
            <tr>
              <th scope="col">Email</th>
              <th scope="col">Roles</th>
              <th scope="col">Authenticator</th>
              <th scope="col">Added</th>
              <th scope="col">Last signed in</th>
            </tr>
          </thead>
          <tbody>
            {staff.map((person) => (
              <tr key={person.user_id}>
                <td data-label="Email" className="break-all">
                  {person.email ?? "No email"}
                  {person.user_id === viewer.userId ? <span className="text-ink2"> (you)</span> : null}
                </td>
                <td data-label="Roles">
                  <div className="[&_details]:border-b-0">
                    {person.roles.map((role) => (
                      <ActionForm key={role} action={revokeRole} summary={`${roleLabel(role)}: remove`}>
                        <input type="hidden" name="user_id" value={person.user_id} />
                        <input type="hidden" name="role" value={role} />
                        <p className="text-sm">
                          {person.user_id === viewer.userId
                            ? `You lose your own ${roleLabel(role)} access at once.`
                            : `${person.email} loses ${roleLabel(role)} access at once.`}
                        </p>
                        <SubmitButton className={button.danger}>Remove {roleLabel(role)}</SubmitButton>
                      </ActionForm>
                    ))}
                  </div>
                </td>
                <td data-label="Authenticator">
                  {person.mfa ? <Badge tone="strong">Set up</Badge> : <Badge>Not set up</Badge>}
                </td>
                <td data-label="Added">{formatDate(person.granted_at)}</td>
                <td data-label="Last signed in">
                  {person.last_sign_in_at ? formatDateTime(person.last_sign_in_at) : "Never"}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </section>

      <section aria-labelledby="invite" className="space-y-3">
        <h2 id="invite" className={heading}>
          Invite someone
        </h2>
        <p className="max-w-prose text-sm">
          Use a work address: an address a member signs in with can&apos;t be staff. Inviting someone
          who already has a role adds another; inviting someone who never signed in sends a new link.
        </p>
        <InviteForm action={inviteStaff}>
          <div>
            <label htmlFor="role" className="mb-1 block text-xs font-medium text-ink2">
              Role
            </label>
            <select id="role" name="role" required defaultValue="" className={input}>
              <option value="" disabled>
                Choose a role
              </option>
              {staffRoles.map((r) => (
                <option key={r.role} value={r.role}>
                  {r.label}: {r.can}
                </option>
              ))}
            </select>
          </div>
        </InviteForm>
      </section>

      <section aria-labelledby="roles" className="space-y-2">
        <h2 id="roles" className={heading}>
          What each role can do
        </h2>
        <dl className="max-w-prose space-y-2 text-sm">
          {staffRoles.map((r) => (
            <div key={r.role}>
              <dt className="font-medium">{r.label}</dt>
              <dd className="text-ink2">{r.can}</dd>
            </div>
          ))}
        </dl>
      </section>
    </div>
  );
}
