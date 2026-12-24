import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { textLink } from "@/components/button";
import { ErrorNotice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { SettingForm } from "@/components/setting-form";
import {
  configError,
  hostManaged,
  hostNote,
  settingName,
  shownValue,
  specFor,
  type AdminConfig,
} from "@/lib/admin/config";
import { hostFacts } from "@/lib/admin/host";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { formatDateTime } from "@/lib/format";
import { ownerOnly } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";
import { changeSetting } from "../actions";

export const metadata: Metadata = { title: "Setting" };

export default async function SettingPage({ params }: PageProps<"/admin/config/[key]">) {
  await requireStaff(ownerOnly);
  const { key } = await params;
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_config");
  if (error) return <ErrorNotice>{configError(rpcCode(error))}</ErrorNotice>;
  const setting = (data as unknown as AdminConfig).config.find((c) => c.key === key);
  if (!setting) notFound();
  const spec = specFor(setting.key);
  const host = hostFacts();
  const managed = hostManaged(setting.key, host);
  const note = hostNote(setting.key, host);

  return (
    <div className="max-w-2xl space-y-5">
      <Link href="/admin/config" className={`${textLink} text-sm`}>
        Settings
      </Link>
      <PageHead
        context={setting.is_public ? "The app and website can read this" : "Only the server reads this"}
        title={settingName(setting.key)}
      />
      <p>{setting.description}</p>
      <dl className="border-t border-b border-t-ink border-b-hairline py-3 text-sm">
        <dt className="text-xs text-ink2">Saved now, since {formatDateTime(setting.updated_at)}</dt>
        <dd className="font-medium break-words">{shownValue(setting.key, setting.value)}</dd>
      </dl>
      {note ? <p className="text-sm">{note}</p> : null}
      {managed ? (
        <p className="border-y border-ink py-3 text-sm break-words">
          Managed on the host. {managed}
        </p>
      ) : spec.kind === "fixed" || !setting.editable ? (
        <p className="text-sm">{spec.kind === "fixed" ? spec.why : "This can't be set here."}</p>
      ) : (
        <SettingForm
          // Starts over once the saved value has changed.
          key={setting.updated_at}
          settingKey={setting.key}
          spec={spec}
          current={setting.value}
          action={changeSetting}
        />
      )}
      {setting.key === "staff_mfa_required" ? (
        <p className="text-sm">
          <Link href="/admin/mfa" className={textLink}>
            Your own authenticator
          </Link>
        </p>
      ) : null}
    </div>
  );
}
