import { SignOutButton } from "@/lib/sign-out-button";

export default function NoAccessPage() {
  return (
    <main className="space-y-4">
      <h1 className="text-2xl font-semibold">No access</h1>
      <p>This account isn&apos;t set up for the partner dashboard or the admin tool.</p>
      <SignOutButton />
    </main>
  );
}
