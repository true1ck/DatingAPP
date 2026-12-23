import { sendMagicLink } from "./actions";

const messages: Record<string, string> = {
  sent: "If that address has access, a sign-in link is on its way.",
  missing: "Enter your email address.",
  failed: "That link didn't work. It may have expired; ask for a new one.",
};

export default async function LoginPage({ searchParams }: PageProps<"/login">) {
  const { status } = await searchParams;
  const message = typeof status === "string" ? messages[status] : undefined;

  return (
    <main className="space-y-4">
      <h1 className="text-2xl font-semibold">Sign in</h1>
      {message ? <p role="status">{message}</p> : null}
      <form action={sendMagicLink} className="space-y-3">
        <label className="block" htmlFor="email">
          Work email
        </label>
        <input
          id="email"
          name="email"
          type="email"
          autoComplete="email"
          required
          className="w-full rounded border p-2"
        />
        <button type="submit" className="rounded border px-4 py-2">
          Email me a link
        </button>
      </form>
    </main>
  );
}
