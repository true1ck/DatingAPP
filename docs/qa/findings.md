# Testing rounds

Each round, separate AI agents use the running product as real people (members on phone-sized screens,
staff, a café partner), alongside load and security tools run against local copies. Other agents fix what
they find, each fix with a test, and the whole suite and the GitHub checks run again.

## What a round cannot show

- No real phone was used. Members were driven in Chromium at phone, foldable and tablet sizes with iPhone
  and Android user agents. GitHub builds the native Android and iOS apps; nobody has run them on a device.
- No screen reader, no real keyboard or edge swipe, no UPI app.
- SMS, email, payments, identity checks and push are stand-ins. No vendor account has been used.
- The people were agents, not members.

## Round 1

112 product findings: 1 blocker, 16 high, 38 medium, 57 low. All were fixed, with the exceptions under
"Still open".

The blocker and high findings:

| What a person saw | Now |
|---|---|
| Typing into chat did nothing after tapping any button | Fixed |
| The introduction card still said "Pick a time" after the date was booked, over or cancelled | Fixed |
| Members without the phone app heard nothing but sign-in codes | Text messages for what needs them |
| Terms and privacy pages showed placeholders as if final | Marked as drafts; legal text still needed |
| A suspended member was not told | Fixed, with a way to appeal |
| "Run this week's matching" did nothing | Fixed |
| Reviewers could not compare a selfie with profile photos | Fixed |
| A read-only staff role could silence a safety alert | Fixed (all levels in round 2) |
| A safety message never reached the safety role | Fixed |
| The matchmaker could not introduce members who had no match | Fixed |
| Closed safety incidents could not be found again | Fixed |
| Cancelling after a partial refund never refunded the rest | Fixed |
| The café event form refused ordinary titles without saying why | Fixed |
| Cafés could not see their bookings | Added, with "We can't host this" |
| An emailed sign-in link failed on a second device | Fixed |
| The delete-account page showed whether a number had an account | Partly fixed; finished in round 2 |

Load: the matching engine ran out of memory at about 2,200 members in one city. It now gets 4 GB on a
16 GB host, and a failed or missing weekly run raises an alert. Live connections and text-message limits
were raised and bounded.

Security: a code review with Cloudflare's security-audit method found nothing critical or high; its
medium findings were fixed. Semgrep, Trivy, Gitleaks, ZAP, Schemathesis and k6 ran against local copies:
no high-risk alert and no way found for one member to read another's data.

## Round 2

67 findings from four fresh testers: no blocker, 12 high (10 different problems, three testers met the
same one), 25 medium, 30 low. All were fixed or answered, with the exceptions under "Still open".

| What a person saw | Now |
|---|---|
| Nothing could be typed into any search list, including Area in sign-up (caused by a round 1 fix) | Fixed |
| The man was not told to pay after she confirmed, and the time lapsed | Told at once, by push and text |
| Asking for other times repeated the first pair, then said there were none | Fixed |
| A café cancelling looked as if nothing had been booked | The app and text name the time taken back |
| After a no-show the app said "You met" | Fixed |
| A rejected job title could not be edited | Fixed |
| Members without the app often got no text for a support reply | Fixed |
| The staff dispute form named the wrong person for the penalty | Fixed |
| Terms and refund pages said dates were free while the app charged | The pages follow the payment settings |

## Round 3

65 findings from four fresh testers (two members, staff and a café, and someone installing the server from
the written guide): 2 blockers, 8 high, 25 medium, 30 low. Two more security reviewers found nothing
critical or high, 5 medium and 2 low.

| What a person saw | Now |
|---|---|
| The guide's step for opening a city left it closed | Fixed |
| A mistyped setup answer was saved and never asked again | Fixed |
| Setup never asked for mail settings, so the owner could not sign in | Fixed |
| A mistyped setting could stop sign-in for everyone | Fixed |
| A support-role account could copy any member's data | Fixed: owner only |
| A failed identity check showed "You're verified" with no way to retake it | Fixed |
| Members without the app missed texts after an earlier one | Fixed |
| Someone accused of not turning up was penalised without being told | Fixed |
| Two yeses to "meet again": only the second person heard | Fixed |
| A declined date time could go untexted | Fixed |

All were fixed.

Security: the sign-in code screens could reveal whether a number had an account or was blocked, one side
of a match could cause repeated texts to the other, and text changed while a reviewer was reading it could
be approved unread. All fixed. One change in behaviour: `sms_daily_cap` now bounds texts to new numbers;
existing members' codes can take the day's total to twice the limit.

## Round 4

56 findings from four testers: no blocker, 1 high, 17 medium, 38 low. Security review: 2 high, 3 medium,
2 low. A live scan of a local copy found nothing new that could be exploited. All were fixed.

| What a person saw | Now |
|---|---|
| The no-show form promised the other person would not hear the answer, and then they did | Fixed |
| The sign-in code screen could still tell whether a number had an account | Fixed |
| Free requests could stop everyone getting a sign-in code for the day | Fixed |

## Round 5

20 findings from three testers: no blocker, 1 high, 2 medium, 17 low. Security review: no high, 1 medium,
4 low. All were fixed, apart from the accepted limits in the runbook.

| What a person saw | Now |
|---|---|
| The consent screen said data was hosted in Mumbai, which is false on your own server | It states what the settings say |
| A no-show claim made near the 14-day limit left the other person no time to answer | Fixed |

The consent notice then became version 2, built from the owner's settings, and was checked twice more:
first 2 high, 3 medium and 4 low findings, then 1 medium and 4 low. All were fixed but one, kept on
purpose: someone who comes back through the waiting list while signed out sees the optional switches off,
and what they then agree to is what is recorded. Members are asked to agree again when what the notice
says about their data grows, and help, check-in, sharing and reporting stay open meanwhile. An Android
build made before this cannot offer those while it asks for an update, so do not hand out older builds.

## Round 6

Two fresh testers, one as a new member from the website to a date and one running the business: no
blocker, 1 high, 2 medium, 12 low.

| What a person saw | Now |
|---|---|
| A pair approved after "Send approved now" was never sent, and nobody was told | It goes with the drop |
| "I'm okay" tapped before the date switched off the date's own check-in and alarm | Check-in opens when the date starts |
| "You both want to meet again" stayed after the other person deleted their account | Says they are no longer available |

Eight of the low findings were fixed too. The other four are under "Still open".

## Round 7

Two testers on paths no earlier round had reached (declining and refunds, bans and erasing, event doors,
the weekly send by the clock): no blocker, 1 high, 2 medium, 9 low. All were fixed.

| What a person saw | Now |
|---|---|
| A banned member could appeal but never read the reply, while staff were told it had arrived | The closed-account screen shows it |
| One person asking for other times twice left the other only able to cancel | Each may ask twice |
| "It can't be undone", yet a member brought back an account staff had ordered erased | It can't be brought back |

## Round 8

One tester trying each fix from rounds 6 and 7 as a user: no blocker, 2 high, 2 medium, 5 low. All were
fixed, except that earlier times still cannot be brought back.

| What a person saw | Now |
|---|---|
| "No strong match this week" after an early send, before the drop | Nothing is said until the drop |
| A banned member, once signed out, could never read the answer to an appeal | They give an email and are answered there |
| A friend's page said "Reached, and safe" because of help settled days earlier | It goes by that date's check-in |
| "Bring it back" offered for an account staff had ordered erased | Says it is being erased |

## Round 9

A last check of the round 8 fixes only: no blocker, no high, 3 medium, 4 low.

| What a person saw | Now |
|---|---|
| Times one person had asked to replace came back, called the other's new ones | They stay gone |
| A friend's page said the member "left, and is fine" when they only said they left | Says they left |
| The reveal was dated by an earlier send than the member's own | Dated by their own |

## Load test of the drop

`node scripts/load/run.mjs --production-limits` (plan section 20): 10,000 members, a drop of 5,000
pairs sent by the staff button, its 10,000 pushes to the stand-in, then k6 with 3,000 members
opening the app over 5 minutes (week, profile, signed photo links) and 500 live chats writing 25
messages a second (the better of the two runs below opened 4,400, by a fault in the script since
fixed). It ran on a 4-core development PC that also ran the load generator and other
test stacks, on the local Supabase stack with production's pool and live-update limits. It did not
go through the production proxy or gateway.

| | Target | Measured |
| --- | --- | --- |
| Drop sent | within 8 s for the staff button | 6.4 to 7.6 s; the button now has 120 s (0295) |
| All 10,000 pushes handed over | by 20:05 | 101 to 109 s, none twice |
| Week, profile, photo links, sending a message | p95 under 400 ms | 58 to 98 ms in the better run, 78 to 248 ms in the busier one; no failures |
| Chat delivery | p95 under 1 s | 1.5 s and 6.7 s during the opens on the shared PC: fixed, below |

### Chat delivery, fixed on 26 December

The live-update server read the database's change log and asked the database, for every change,
which open chats might see it, one change after another. The cost grew with messages times open
chats. Now the database sends each update once, to a private channel of the member it is for, and
access is checked only when the channel is joined (migration 0320). The same test before and after,
on a 4-core PC with nothing else running:

| 95% of messages arrive within | Before | After |
| --- | --- | --- |
| 500 live chats | 0.66 s | 0.01 s |
| 500 live chats, PC kept busy by other work | 0.73 s | 0.02 s |
| 1,500 live chats (`--chats 1500`) | 170 s, and 6 in 10 had not arrived | 0.01 s, all arrived |

The drop takes about half a second longer to send, since it now tells each member as it goes
(6.5 s), and an app that was open heard it 6.6 s after the button was pressed. Not measured:
through the production proxy, on the real PC, or with phones on mobile data.

## Plan check (25 December)

Testers try what exists, so two read-only checks compared the plan with the code. They found 2 gaps that
should block launch and about 20 others. These are now built, with automated tests.

| Was missing | Now |
|---|---|
| No way to tell affected members about a data breach | Owner's page and a runbook |
| Logs kept for days; the privacy policy promises a year | Kept 400 days and backed up |
| No cost for late cancelling; no repeat identity checks; no face check for banned people | Built |
| The matching age range setting did nothing | Applied to weekly and event matching |
| Members could not add an email, so receipts never arrived | Added, confirmed by a code |
| No fairness report, date-feedback screen, monitoring, load test or dependency scanning | Built |
| No launch gates or runbooks for incidents, drop night and data requests | Written |
| Cafés could not say who came; sign-up source was not recorded | Built |

Not built on purpose: a sign-in code by phone call (needs the text provider), in-app purchase as a second
way to pay, chat before a booking, blurred private photos, an emailed data file. A picked time is held for
24 hours, not the plan's 2; it is a setting.

## Where this stands (25 December)

- Every blocker and high finding from all nine rounds is fixed, each with a test.
- The last check was narrow and found nothing serious. Broad rounds went on finding a serious fault in
  some corner until no untried path was left, so expect real use to find more.
- Nothing here has met a real phone, a real vendor or a real member. Start with a small trial among people
  you know, and open to the public after that.
- What the plan check added has automated tests, but no tester has used it yet.

## Still open

- Legal text: company details are blank, and the terms, refund, privacy and consent wording needs a
  lawyer. Parts of it change when settings change.
- There is no staff screen for changing a member's phone number, on purpose; the runbook has the steps.
- Staff cannot move a booked date. Cancelling the time makes both members pick again.
- A staff review decision has no undo; a refused profile can be reopened.
- An event guest can be reported in the app only while the event still shows them; later, through the
  safety team.
- After a block that follows a date, the feedback form calls the other person "A member".
- Text messages carry no link.
- A café is told about another partner's event at its place, not asked.
- A lost staff authenticator needs another owner, or the runbook step.
- The web app fetches fallback fonts for other scripts from Google; the privacy notice says so.
- The maintenance and forced-update screens block everything, the safety screens included.
- Accepted limits on sign-in codes are listed in the runbook.
- A held pair still counts toward both members' limit for the week, and there is no "drop this pair".
- No screen shows the audit log of setting and staff changes.
- Other dating apps already use the name "Mila", from search results. Settle the name before publishing.
- Once new times are asked for, the earlier ones cannot be brought back.
- A banned member who is signed out gets no sign-in code and no text about the ban. They are answered by
  the email they gave with an appeal.
- The screen for an erasure staff ordered gives no reason or contact.
- After one person deletes their account, the other's Updates can lose an entry that was held overnight.
