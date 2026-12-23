import { requirePartner } from "@/lib/auth";

export default async function PartnerHome() {
  await requirePartner();
  return <p>Events, codes and earnings arrive in the partner milestone.</p>;
}
