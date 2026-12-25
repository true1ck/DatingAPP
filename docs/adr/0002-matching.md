# ADR 0002: matching choices the plan left open

## Where eligibility lives

Who may be in a pool, and which pairs are ruled out, are SQL functions
(`0015_matching_ops.sql`). The engine, the review tool's swap list and the send job all ask the
same ones, so a block or a report made after a run still stops the send.

## Choices

- **Never twice** covers every introduction anyone saw. A pair that was proposed and never sent can
  be proposed again in a later week, unless a reviewer deliberately held it.
- **Waiting.** A man with nothing from the last two drops gets his best pair above the bar, so he
  is not passed over a third time. The partner's weakest pair makes room if needed, never at the
  cost of another man who has been waiting.
- **Weekly limits** count the whole week, so a re-run tops people up and does not double them.
  Re-runs go out with the Thursday drop, and the week is judged once for ignored introductions.
- **A score part that can't be computed** (no embedding yet, no taste history) is left out and the
  other weights are scaled up. Counting it as zero would punish new members.
- **Learned taste** never uses religion or languages. Those count only when a member says so in
  their preferences.
- **Notes** are limited to 220 characters (`intro_note_max_chars`); `note_max_chars` is for the
  note a member sends with a yes. The model sees interview answers, prompts and the strongest
  score parts, with no names, photos or ids. Religion is included only when both say it matters
  and share it; health is never included. Anything that breaks the rules becomes the template.
- **"No strong match"** is sent to pool members who had no pair, or whose pair a reviewer held. It
  is not sent to someone whose pair nobody reviewed in time, because it would be untrue.
- **Ignored introductions** lower reliability by 0.1 (floor 0.5); answering raises it by 0.05.
  Two ignored weeks running pause introductions (`pause_after_ignored_weeks`). This is on
  (`count_ignored_intros`) now that members can answer. A week is not counted against someone whose
  only counterpart was on hold, or who had less than a day before the other side passed.
- **Matching ages** (`matching_age_range`) limit the weekly and event runs, not hand picks, which
  are staff's own choice. A member outside them is told which ages are matched.
- **Cancelling.** A member cancelling an agreed time less than 6 hours ahead loses 0.15
  reliability; two cancellations of an agreed time in 30 days, whatever the notice, pause
  introductions for a week.
- **New selfies.** Once one is overdue (or staff ask), the member is introduced to nobody by any
  route until it has been sent (or, for a staff request, accepted). Chats and dates go on.
- **Two worlds.** A run matches real members or, when a manual run asks for it, test members
  (`+91 00` numbers); never both. A test run releases only test pairs and the drop watch ignores it.
- **The weekly run starts from the database** (`start_weekly_runs`), due from Wednesday 23:00 IST
  until Thursday 19:30, so a machine that was off at 23:00 catches up.
- **The engine has its own database role** (`mila_engine`) with column grants. It skips row-level
  security, so the grants are its limit; it still reads interview answers and preferences.
- **Runs are answered at once** (`202`) and carried out in the background, because a large city can
  outlast the caller's timeout. A failed run is recorded in `match_runs` with the error's type only.

## Open items

- The note model has never been called for real; only the rules and the fallback are tested.
  Read the first few dozen notes before switching review off for a city.
- `require_pair_review` should stay on until real runs have been reviewed for several weeks.
- The score weights and the 0.6 bar are the plan's starting values. They have only been run on
  made-up members, so how many real members clear the bar is unknown.
