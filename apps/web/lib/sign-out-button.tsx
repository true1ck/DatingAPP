export function SignOutButton() {
  return (
    <form action="/auth/sign-out" method="post">
      <button type="submit" className="rounded border px-4 py-2">
        Sign out
      </button>
    </form>
  );
}
