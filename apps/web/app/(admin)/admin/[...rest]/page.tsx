import { notFound } from "next/navigation";
import { requireStaff } from "@/lib/auth";

// A staff address with nothing at it stays inside the staff pages, menu and all.
export default async function Nothing() {
  await requireStaff();
  notFound();
}
