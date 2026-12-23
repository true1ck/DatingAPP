import Link from "next/link";
import { requireStaff } from "@/lib/auth";

export default async function AdminHome() {
  // Layouts don't re-run on every navigation, so each page checks for itself.
  await requireStaff();
  return (
    <nav>
      <ul className="list-disc pl-5">
        <li>
          <Link href="/admin/review">Profile review</Link>
        </li>
        <li>
          <Link href="/admin/edits">Edits and flags</Link>
        </li>
        <li>
          <Link href="/admin/matches">Match review</Link>
        </li>
      </ul>
    </nav>
  );
}
