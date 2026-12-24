import Link from "next/link";
import {
  categoryWords,
  outcomeWords,
  type IncidentRecord,
  type Person,
} from "@/lib/admin/safety";
import { formatDateTime } from "@/lib/format";
import { textLink } from "./button";

const who = (person: Person | null) => (person ? person.first_name || "Unnamed" : "a deleted account");

/** One call for help or missed check-in: who, where, how it ended and who took it. */
export function IncidentSummary({
  incident,
  link,
}: {
  incident: IncidentRecord;
  /** Safety staff may open it. */
  link?: boolean;
}) {
  const title = `${categoryWords(incident.reason ?? "missed")}: ${who(incident.member)}`;
  return (
    <div className="space-y-1 text-sm">
      <p className="font-medium">
        {link ? (
          <Link href={`/admin/safety/checkin/${incident.checkin_id}`} className={textLink}>
            {title}
          </Link>
        ) : (
          title
        )}{" "}
        · {outcomeWords(incident.outcome)}
      </p>
      <p>
        {formatDateTime(incident.opened_at)}
        {incident.venue_name ? ` · ${incident.venue_name}` : ""}
        {incident.starts_at ? `, date at ${formatDateTime(incident.starts_at)}` : ""}
        {incident.other ? ` · with ${who(incident.other)}` : ""}
      </p>
      {incident.handled_by ? (
        <p className="text-ink2">
          {incident.resolved_at ? "Closed" : "Taken on"} by {incident.handled_by}
          {incident.resolved_at ? `, ${formatDateTime(incident.resolved_at)}` : ""}
        </p>
      ) : null}
      {incident.note ? <p className="break-words whitespace-pre-wrap">{incident.note}</p> : null}
    </div>
  );
}
