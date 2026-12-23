import type { Metadata } from "next";
import { AppOnly } from "@/components/app-only";

export const metadata: Metadata = { title: "Back to the app", robots: { index: false } };

export default function Page() {
  return (
    <AppOnly
      title="Back to the app"
      text="You can go back to Mila now. The app shows where your check has got to."
      path="/verified"
    />
  );
}
