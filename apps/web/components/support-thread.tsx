import { deliveryWords, type SupportReply } from "@/lib/admin/support";
import { formatDateTime } from "@/lib/format";

/** What has been said since the first message, by both sides, oldest first. */
export function SupportThread({ replies, viewer }: { replies: SupportReply[]; viewer: string }) {
  if (replies.length === 0) return null;
  return (
    <ul className="mt-3 max-w-prose border-l border-hairline pl-3 text-sm" aria-label="Replies sent">
      {replies.map((reply) => {
        const who =
          reply.from === "member"
            ? "They wrote"
            : reply.by === viewer
              ? "You"
              : (reply.by_email ?? "A colleague");
        const delivery = deliveryWords(reply.delivery);
        return (
          <li key={`${reply.from}-${reply.at}`} className="py-1">
            <span className={`block text-xs ${reply.from === "member" ? "font-medium" : "text-ink2"}`}>
              {who}, {formatDateTime(reply.at)}
              {delivery ? ` · ${delivery}` : ""}
            </span>
            <span className="break-words whitespace-pre-wrap">{reply.text}</span>
          </li>
        );
      })}
    </ul>
  );
}
