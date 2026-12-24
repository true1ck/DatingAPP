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

## Still open

- Legal text: company details are blank, and the terms, refund and privacy wording needs a lawyer. The
  payment sentences on the terms and refund pages change when the payment settings change.
- There is no staff screen for changing a member's phone number, on purpose; the runbook has the steps.
- Staff cannot move a booked date. Cancelling the time makes both members pick again.
- A staff review decision has no undo; a refused profile can be reopened.
- A meeting that only happened at an event cannot be reported after the other person blocks you.
- After a block that follows a date, the feedback form calls the other person "A member".
- Text messages carry no link.
- The web app fetches fallback fonts for other scripts from Google; the privacy notice says so.
