import type { Metadata } from "next";
import Link from "next/link";
import { ActionForm } from "@/components/action-form";
import { Badge } from "@/components/badge";
import { button, input, textLink } from "@/components/button";
import { InviteForm } from "@/components/invite-form";
import { Empty, ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { PartnerForm } from "@/components/partner-form";
import { ResendLink } from "@/components/resend-link";
import { SubmitButton } from "@/components/submit-button";
import {
  kindLabel,
  partnerError,
  partnerNotice,
  partnerState,
  switchOffCafeWords,
  vettingChecks,
} from "@/lib/admin/partners";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { formatDate, formatDateTime } from "@/lib/format";
import { ownerOnly } from "@/lib/roles";
import type { AdminPartner, PartnerUser } from "@/lib/rpc/partners";
import { createClient } from "@/lib/supabase/server";
import {
  invitePartnerUser,
  removePartnerUser,
  resendPartnerLink,
  setPartnerActive,
  vetPartner,
} from "../actions";

export const metadata: Metadata = { title: "Partner" };

const heading = "border-b border-ink pb-1 font-serif text-[28px] leading-tight";

function Vetting({ partner }: { partner: AdminPartner }) {
  const record = partner.vetting;
  return (
    <section aria-labelledby="vetting" className="space-y-3">
      <h2 id="vetting" className={heading}>
        Vetting
      </h2>
      <p className="max-w-prose text-sm">
        All four have to be done before their events can be approved and shown to members.
        {record?.at ? ` Last recorded ${formatDate(record.at)}.` : " Nothing has been recorded yet."}
      </p>
      <ActionForm key={record?.at ?? "none"} action={vetPartner} className="max-w-xl">
        <input type="hidden" name="partner_id" value={partner.id} />
        <fieldset>
          <legend className="sr-only">Checks that are done</legend>
          {vettingChecks.map((check) => (
            <label key={check.key} className="flex min-h-11 items-center gap-3 text-sm side:min-h-9">
              <input
                type="checkbox"
                name={check.key}
                defaultChecked={record?.[check.key] ?? false}
                className="size-5 shrink-0 accent-ink"
              />
              {check.label}
            </label>
          ))}
        </fieldset>
        <div>
          <label htmlFor="note" className="mb-1 block text-xs font-medium text-ink2">
            Note (who you spoke to, anything to remember)
          </label>
          <textarea
            id="note"
            name="note"
            rows={2}
            maxLength={500}
            defaultValue={record?.note ?? ""}
            className={input}
          />
        </div>
        <SubmitButton className={button.primary}>Record vetting</SubmitButton>
      </ActionForm>
    </section>
  );
}

function People({ partner, users }: { partner: AdminPartner; users: PartnerUser[] }) {
  return (
    <section aria-labelledby="people" className="space-y-3">
      <h2 id="people" className={heading}>
        People who can sign in
      </h2>
      {users.length === 0 ? (
        <Empty>Nobody yet. Invite the person who will run their events and check guests in.</Empty>
      ) : (
        <table className="table text-sm">
          <thead>
            <tr>
              <th scope="col">Email</th>
              <th scope="col">Added</th>
              <th scope="col">Last signed in</th>
              <th scope="col">Access</th>
            </tr>
          </thead>
          <tbody>
            {users.map((user) => (
              <tr key={user.user_id}>
                <td data-label="Email" className="break-all">
                  {user.email}
                </td>
                <td data-label="Added">{formatDate(user.added_at)}</td>
                <td data-label="Last signed in">
                  {user.last_sign_in_at ? formatDateTime(user.last_sign_in_at) : "Never"}
                </td>
                <td data-label="Access">
                  <div className="space-y-2 [&_details]:border-b-0">
                    {partner.is_active ? (
                      <ResendLink
                        action={resendPartnerLink}
                        email={user.email}
                        fields={{ partner_id: partner.id, user_id: user.user_id }}
                      />
                    ) : null}
                    <ActionForm action={removePartnerUser} summary={`Remove ${user.email}`} danger>
                      <input type="hidden" name="partner_id" value={partner.id} />
                      <input type="hidden" name="user_id" value={user.user_id} />
                      <p className="text-sm">They can no longer open the dashboard or check guests in.</p>
                      <SubmitButton className={button.danger}>Remove access</SubmitButton>
                    </ActionForm>
                  </div>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}

      <h3 className="pt-2 text-sm font-medium">Invite someone</h3>
      {partner.is_active ? (
        <>
          <p className="max-w-prose text-sm text-ink2">
            They get a link that signs them in once. Later they sign in at /login with the same
            address, which needs the site&apos;s email to be set up. Without it, or if the link ran out,
            send them a new one from the list above.
          </p>
          <InviteForm action={invitePartnerUser}>
            <input type="hidden" name="partner_id" value={partner.id} />
          </InviteForm>
        </>
      ) : (
        <p className="text-sm">Switch this partner on before inviting anyone.</p>
      )}
    </section>
  );
}

function Switch({ partner }: { partner: AdminPartner }) {
  return (
    <section aria-label={partner.is_active ? "Switch off" : "Switch on"} className="max-w-xl">
      <div className="border-t border-ink">
        <ActionForm
          action={setPartnerActive}
          summary={partner.is_active ? "Switch this partner off" : "Switch this partner on again"}
          danger={partner.is_active}
        >
          <input type="hidden" name="partner_id" value={partner.id} />
          <input type="hidden" name="active" value={String(!partner.is_active)} />
          {partner.is_active ? (
            <>
              <p className="text-sm">
                Their coming events are cancelled and the guests told, their codes stop working and
                their dashboard closes. Cancelled events don&apos;t come back.
              </p>
              {switchOffCafeWords(partner.cafes ?? []).map((line) => (
                <p key={line} className="text-sm font-medium">
                  {line}
                </p>
              ))}
              <SubmitButton className={button.danger}>Switch off</SubmitButton>
            </>
          ) : (
            <>
              <p className="text-sm">
                Their dashboard and codes work again. Events cancelled when they were switched off stay
                cancelled, and their cafés stay closed until you open each under Venues.
              </p>
              <SubmitButton className={button.primary}>Switch on</SubmitButton>
            </>
          )}
        </ActionForm>
      </div>
    </section>
  );
}

export default async function PartnerPage({
  params,
  searchParams,
}: PageProps<"/admin/partners/[id]">) {
  await requireStaff(ownerOnly);
  const [{ id }, query] = await Promise.all([params, searchParams]);
  const supabase = await createClient();
  const [listed, cities] = await Promise.all([
    supabase.rpc("admin_partners"),
    supabase.from("cities").select("code, name").order("name"),
  ]);
  if (listed.error) return <ErrorNotice>{partnerError(rpcCode(listed.error))}</ErrorNotice>;
  if (cities.error) throw new Error(`could not list cities: ${cities.error.code}`);

  const partner = isUuid(id)
    ? (listed.data as unknown as AdminPartner[]).find((p) => p.id === id)
    : undefined;
  if (!partner) {
    return (
      <div className="space-y-6">
        <PageHead title="Partners" />
        <Empty>That partner doesn&apos;t exist.</Empty>
        <Link href="/admin/partners" className={button.quiet}>
          All partners
        </Link>
      </div>
    );
  }

  const users = await supabase.rpc("admin_partner_users", { partner_id: partner.id });
  if (users.error) throw new Error(`admin_partner_users failed: ${rpcCode(users.error)}`);

  const state = partnerState(partner);
  const notice = partnerNotice(query.done);
  const city = cities.data.find((c) => c.code === partner.city_code)?.name ?? partner.city_code;
  return (
    <div className="space-y-8">
      <PageHead
        context={
          <>
            <Link href="/admin/partners" className={textLink}>
              All partners
            </Link>
            {` · ${kindLabel(partner.kind)} · ${city}`}
          </>
        }
        title={partner.name}
      />
      {notice ? <Notice>{notice}</Notice> : null}
      <p className="flex flex-wrap items-center gap-2 text-sm">
        <Badge tone={state.tone}>{state.label}</Badge>
        <span>
          {partner.events} {partner.events === 1 ? "event" : "events"} so far.
        </span>
      </p>
      {partner.held ? (
        <ErrorNotice>
          A serious safety report from one of their events is open, so members can&apos;t see what
          they have coming. It lifts when the report is closed.
        </ErrorNotice>
      ) : null}

      <Vetting partner={partner} />
      <People partner={partner} users={users.data as unknown as PartnerUser[]} />

      <section aria-labelledby="details" className="space-y-3">
        <h2 id="details" className={heading}>
          Details
        </h2>
        <PartnerForm partner={partner} cities={cities.data} />
      </section>

      <Switch partner={partner} />
    </div>
  );
}
