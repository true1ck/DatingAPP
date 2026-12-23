import { button } from "./button";

export function SignOutButton() {
  return (
    <form action="/auth/sign-out" method="post">
      <button type="submit" className={button.quiet}>
        Sign out
      </button>
    </form>
  );
}
