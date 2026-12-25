"use client";

// The result of a video call. Nothing is typed that Mila doesn't keep: a date
// of birth, a name, the gender, the kind of ID and its last four characters.

import { useState, useSyncExternalStore } from "react";
import { failCheck, passCheck } from "@/app/(admin)/admin/verification/actions";
import { docKinds, underAge } from "@/lib/admin/verification";
import { ActionForm } from "./action-form";
import { button, input } from "./button";
import { PatternInput } from "./pattern-input";
import { SubmitButton } from "./submit-button";

type Props = {
  verificationId: string;
  /** Today in India, `yyyy-mm-dd`. */
  today: string;
  minAge: number;
};

const label = "mb-1 block text-xs font-medium text-ink2";
const hint = "mt-1 text-xs text-ink2";
const tick = "flex min-h-11 items-center gap-2 text-sm side:min-h-9 [&>input]:size-5 [&>input]:shrink-0";

const never = () => () => {};

/**
 * The date of birth, with what it would do if it is under age. Without scripts
 * the tick box is always there, because the page can't work the age out.
 */
function BirthDate({
  id,
  dob,
  onChange,
  required,
  today,
  minAge,
}: {
  id: string;
  dob: string;
  onChange: (value: string) => void;
  required: boolean;
} & Pick<Props, "today" | "minAge">) {
  const scripted = useSyncExternalStore(never, () => true, () => false);
  const young = dob !== "" && dob <= today && underAge(dob, today, minAge);
  return (
    <div className="space-y-2">
      <div>
        <label htmlFor={id} className={label}>
          {required ? "Date of birth on the ID" : "Date of birth, if you saw it (optional)"}
        </label>
        <input
          id={id}
          name="dob"
          type="date"
          required={required}
          min="1900-01-01"
          max={today}
          autoComplete="off"
          onChange={(event) => onChange(event.target.value)}
          className={`${input} max-w-52`}
        />
      </div>
      {young || !scripted ? (
        <div className="border-y border-t-danger border-b-hairline py-2">
          <p role={young ? "alert" : undefined} className="text-sm text-danger">
            {young ? "They are under " : "If they are under "}
            {minAge}. Saving this closes their account, blocks their number for 90 days and erases
            what they gave us, whichever button you press. Check the date first.
          </p>
          <label className={tick}>
            <input type="checkbox" name="confirm_underage" value="yes" />
            Close this account: they are under {minAge}
          </label>
        </div>
      ) : null}
    </div>
  );
}

export function PassForm({ verificationId, today, minAge }: Props) {
  const [dob, setDob] = useState("");
  // Under age, only the date matters: nothing else is sent.
  const full = !(dob !== "" && underAge(dob, today, minAge));
  return (
    <ActionForm action={passCheck} className="max-w-md">
      <input type="hidden" name="verification_id" value={verificationId} />
      <BirthDate id="pass-dob" dob={dob} onChange={setDob} required today={today} minAge={minAge} />
      <div>
        <label htmlFor="pass-kind" className={label}>
          Kind of ID
        </label>
        <select id="pass-kind" name="doc_kind" required={full} defaultValue="" className={input}>
          <option value="" disabled>
            Choose one
          </option>
          {docKinds.map((kind) => (
            <option key={kind.value} value={kind.value}>
              {kind.label}
            </option>
          ))}
        </select>
      </div>
      <div>
        <label htmlFor="pass-last4" className={label}>
          Last four characters of the ID number
        </label>
        {/* No maxLength: it would keep the first four of a number pasted whole. */}
        <PatternInput
          id="pass-last4"
          name="doc_last4"
          required={full}
          pattern="[A-Za-z0-9]{4}"
          message="Only the last four letters or digits, never the whole number."
          autoComplete="off"
          spellCheck={false}
          aria-describedby="pass-last4-hint"
          className={`${input} max-w-32 uppercase`}
        />
        <p id="pass-last4-hint" className={hint}>
          Only the last four. Never the whole number, and never a picture of the ID.
        </p>
      </div>
      <div>
        <label htmlFor="pass-name" className={label}>
          Name as on the ID (optional)
        </label>
        <PatternInput
          id="pass-name"
          name="legal_name"
          maxLength={120}
          autoComplete="off"
          pattern="[^0-9]*"
          message="A name has no digits. Never write an ID number here."
          className={input}
        />
      </div>
      <div>
        <label htmlFor="pass-gender" className={label}>
          Gender shown on the ID (optional)
        </label>
        <select id="pass-gender" name="doc_gender" defaultValue="" className={input}>
          <option value="">Not shown, or neither of these</option>
          <option value="woman">Woman</option>
          <option value="man">Man</option>
        </select>
        <p className={hint}>
          If their profile says otherwise, a reviewer is asked to look. It decides nothing by
          itself.
        </p>
      </div>
      <label className={tick}>
        <input type="checkbox" name="face_matches" value="yes" required={full} />
        The person on the call is the person in the selfie
      </label>
      <SubmitButton className={button.primary}>Pass the check</SubmitButton>
    </ActionForm>
  );
}

export function FailForm({ verificationId, today, minAge }: Props) {
  const [dob, setDob] = useState("");
  const young = dob !== "" && underAge(dob, today, minAge);
  return (
    <ActionForm action={failCheck} summary="Fail this check" danger>
      <input type="hidden" name="verification_id" value={verificationId} />
      <p className="text-sm">
        The app tells them the check didn&apos;t pass. They can try again with a new selfie, three
        times a day. Don&apos;t fail someone for not answering.
      </p>
      <div>
        <label htmlFor="fail-reason" className={label}>
          Why it failed
        </label>
        <textarea
          id="fail-reason"
          name="reason"
          required={!young}
          minLength={5}
          maxLength={500}
          aria-describedby="fail-reason-hint"
          className={`${input} min-h-20 side:min-h-20`}
        />
        <p id="fail-reason-hint" className={hint}>
          For staff; they don&apos;t see it. Don&apos;t write an ID number here.
        </p>
      </div>
      <label className={tick}>
        <input type="checkbox" name="face_differs" value="yes" />
        The person on the call is not the person in the selfie
      </label>
      <BirthDate id="fail-dob" dob={dob} onChange={setDob} required={false} today={today} minAge={minAge} />
      <SubmitButton className={button.danger}>Fail the check</SubmitButton>
    </ActionForm>
  );
}
