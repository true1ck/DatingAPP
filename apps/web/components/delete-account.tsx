"use client";

// Deleting an account without the app. The sign-in lives in this page's memory
// only: no cookie, nothing stored, gone when the page closes.

import { createClient, FunctionsHttpError, type SupabaseClient } from "@supabase/supabase-js";
import {
  useEffect,
  useRef,
  useState,
  useSyncExternalStore,
  type FormEvent,
  type ReactNode,
} from "react";
import {
  codeRequestProblem,
  deleteProblem,
  indianMobile,
  verifyProblem,
} from "@/lib/delete-account";
import { formatDate } from "@/lib/format";
import { button, input } from "./button";

type Step =
  | { name: "phone" }
  | { name: "code"; phone: string }
  | { name: "confirm" }
  /** A date is booked, and deleting would cancel it. */
  | { name: "date" }
  | { name: "done"; on: string };

const label = "mb-1 block text-xs font-medium text-ink2";
const heading = "font-serif text-[28px] leading-tight focus:outline-none";

const never = () => () => {};

/** How long before the page says what to do about a code that hasn't come. */
const CODE_DUE_MS = 30_000;

/**
 * For everyone, once a code should have come: the answer to asking for one is
 * the same whether or not it could be sent.
 */
function NoCodeYet({ write }: { write: ReactNode }) {
  const [due, setDue] = useState(false);
  useEffect(() => {
    const timer = setTimeout(() => setDue(true), CODE_DUE_MS);
    return () => clearTimeout(timer);
  }, []);
  return (
    <p role="status" className="text-sm empty:hidden">
      {due ? <>No code yet? Try again later, or write to {write}.</> : null}
    </p>
  );
}

export function DeleteAccount({
  url,
  apiKey,
  write,
}: {
  url: string;
  apiKey: string;
  /** A link for writing to support. */
  write: ReactNode;
}) {
  const [step, setStep] = useState<Step>({ name: "phone" });
  const [typed, setTyped] = useState("");
  const [problem, setProblem] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  // False on the server, so that nothing can be sent before this script runs.
  const ready = useSyncExternalStore(
    never,
    () => true,
    () => false,
  );
  const client = useRef<SupabaseClient | null>(null);
  const title = useRef<HTMLHeadingElement>(null);
  const moved = useRef(false);

  const supabase = () =>
    (client.current ??= createClient(url, apiKey, {
      auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
    }));

  const go = (next: Step) => {
    moved.current = true;
    setTyped("");
    setProblem(null);
    setStep(next);
  };

  useEffect(() => {
    if (moved.current) title.current?.focus();
  }, [step.name]);

  async function run(event: FormEvent, work: () => Promise<void>) {
    event.preventDefault();
    setBusy(true);
    setProblem(null);
    try {
      await work();
    } catch {
      setProblem("That didn't work. Check your connection and try again.");
    } finally {
      setBusy(false);
    }
  }

  const sendCode = (event: FormEvent) =>
    run(event, async () => {
      const phone = indianMobile(typed);
      if (!phone) return setProblem("Enter a 10 digit Indian mobile number.");
      // Through this site's server: it says the same for every number.
      const { status } = await fetch("/delete-account/code", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ phone }),
      });
      const why = codeRequestProblem(status);
      if (why) return setProblem(why);
      go({ name: "code", phone });
    });

  const signIn = (event: FormEvent) =>
    run(event, async () => {
      if (step.name !== "code") return;
      const { phone } = step;
      const token = typed.replace(/\s/g, "");
      if (!/^\d{6}$/.test(token)) return setProblem("Enter the 6 digit code.");
      const { error } = await supabase().auth.verifyOtp({ phone, token, type: "sms" });
      if (error) return setProblem(verifyProblem(error));
      go({ name: "confirm" });
    });

  async function remove(evenWithDate: boolean) {
    const { data, error } = await supabase().functions.invoke<{ hard_delete_on: string }>(
      "delete-my-account",
      { body: { confirm: "DELETE", ...(evenWithDate ? { even_with_date: true } : {}) } },
    );
    if (error) {
      const body =
        error instanceof FunctionsHttpError
          ? await (error.context as Response).json().catch(() => null)
          : null;
      const code = String(body?.error?.code ?? "");
      if (code === "active_date_soon") return go({ name: "date" });
      return setProblem(deleteProblem(code));
    }
    // The server has ended every session; this forgets ours.
    await supabase().auth.signOut({ scope: "local" });
    client.current = null;
    go({ name: "done", on: data!.hard_delete_on });
  }

  const confirm = (event: FormEvent) =>
    run(event, async () => {
      if (typed.trim() !== "DELETE") return setProblem("Type DELETE, in capitals.");
      await remove(false);
    });

  const startAgain = () => {
    client.current = null;
    go({ name: "phone" });
  };

  const field = (
    id: string,
    text: string,
    props: { inputMode?: "numeric"; autoComplete: string; maxLength: number },
  ) => (
    <div>
      <label htmlFor={id} className={label}>
        {text}
      </label>
      <input
        id={id}
        value={typed}
        onChange={(event) => setTyped(event.target.value)}
        required
        aria-invalid={problem ? true : undefined}
        aria-describedby={problem ? "delete-problem" : undefined}
        className={`${input} max-w-72`}
        {...props}
      />
    </div>
  );

  return (
    <section aria-labelledby="delete-step" className="space-y-4 border-y border-ink py-5">
      <h2 id="delete-step" ref={title} tabIndex={-1} className={heading}>
        {step.name === "phone"
          ? "Confirm your number"
          : step.name === "code"
            ? "Enter the code"
            : step.name === "confirm"
              ? "Delete your account"
              : step.name === "date"
                ? "You have a date booked"
                : "Your account is closed"}
      </h2>

      <p id="delete-problem" role="alert" className="text-sm text-danger empty:hidden">
        {problem}
      </p>

      {step.name === "phone" ? (
        <form method="post" onSubmit={sendCode} className="space-y-3">
          {field("phone", "Mobile number you signed up with (+91)", {
            inputMode: "numeric",
            autoComplete: "tel-national",
            maxLength: 16,
          })}
          <button type="submit" className={button.primary} disabled={!ready || busy}>
            Send me a code
          </button>
        </form>
      ) : null}

      {step.name === "code" ? (
        <form method="post" onSubmit={signIn} className="space-y-3">
          <p className="text-sm">
            If {step.phone} has a Mila account, we have sent it a 6 digit code. It works for 10
            minutes.
          </p>
          {field("code", "Code from the text message", {
            inputMode: "numeric",
            autoComplete: "one-time-code",
            maxLength: 8,
          })}
          <div className="flex flex-wrap gap-2">
            <button type="submit" className={button.primary} disabled={busy}>
              Continue
            </button>
            <button type="button" className={button.quiet} onClick={startAgain}>
              Use another number
            </button>
          </div>
          <NoCodeYet write={write} />
        </form>
      ) : null}

      {step.name === "confirm" ? (
        <form method="post" onSubmit={confirm} className="space-y-3">
          <p className="text-sm">
            This closes your account now. It can&apos;t be undone from this page.
          </p>
          {field("word", "Type DELETE to confirm", { autoComplete: "off", maxLength: 10 })}
          <button type="submit" className={button.danger} disabled={busy}>
            Delete my account
          </button>
        </form>
      ) : null}

      {step.name === "date" ? (
        <form method="post" onSubmit={(event) => run(event, () => remove(true))} className="space-y-3">
          <p className="max-w-prose text-sm">
            Deleting your account cancels it, and the other person is told the date is off. If you
            paid and it is 6 hours or less away, you don&apos;t get the money back.
          </p>
          <div className="flex flex-wrap gap-2">
            <button type="submit" className={button.danger} disabled={busy}>
              Cancel the date and delete
            </button>
            <button type="button" className={button.quiet} onClick={startAgain}>
              Keep my account
            </button>
          </div>
        </form>
      ) : null}

      {step.name === "done" ? (
        <p role="status" className="max-w-prose text-sm">
          It is hidden now and will be erased on {formatDate(step.on)}. Until then you can get it back
          by signing in to the app.
        </p>
      ) : null}
    </section>
  );
}
