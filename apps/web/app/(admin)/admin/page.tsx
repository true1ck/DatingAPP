import { requireStaff } from "@/lib/auth";

export default async function AdminHome() {
  // Layouts don't re-run on every navigation, so each page checks for itself.
  await requireStaff();
  return <p>Review queues and match review arrive in milestones M2 and M3.</p>;
}
