import { redirect } from "next/navigation";
import { getViewer, homePath } from "@/lib/auth";

export default async function Home() {
  const viewer = await getViewer();
  redirect(viewer ? homePath(viewer) : "/login");
}
