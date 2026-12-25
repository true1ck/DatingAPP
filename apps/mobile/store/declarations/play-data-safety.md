# Google Play: Data safety

Play Console, Policy and programs, App content, Data safety. **CONFIRM** marks what depends on how
you run the service.

## Overview questions

| Question | Answer |
| --- | --- |
| Does your app collect or share any of the required user data types? | Yes |
| Is all of the user data encrypted in transit? | Yes (release builds refuse a server address without `https://`) |
| How do users create an account? | Username and other authentication (phone number and one-time code). **CONFIRM** the closest wording on the form |
| Account deletion URL | `https://<your domain>/delete-account` |
| Can users request that some data is deleted without deleting the account? | No. **CONFIRM** (they can change or remove photos and answers in the app) |
| Independent security review | No |

## Data shared with third parties

**None declared. CONFIRM.** The companies that run parts of the service for you (hosting, SMS,
push, email, ID and photo checks, payments, error reports, analytics, the optional AI checks) work
on your instructions, which Google does not count as sharing. What a member does on purpose goes
where they expect: the café gets both first names and the time of a booking, an event host sees a
guest's first name and initial, a friend sees the date link, other members see the profile. You give
data to the authorities only where the law requires.

## Data collected

"Optional" means a member can use the app without giving it. Nothing is processed only in memory.

| Data type | Collected | Required or optional | Purposes |
| --- | --- | --- | --- |
| Approximate location (city and neighbourhood the member picks) | Yes | Required | App functionality, Personalization, Analytics (the city, with PostHog and consent) |
| Precise location | No | | |
| Name | Yes | Required | App functionality, Account management |
| Email address (only if the member adds one under You) | Yes | Optional | App functionality, Account management |
| User IDs | Yes | Required | App functionality, Account management, Analytics |
| Phone number | Yes | Required | App functionality, Account management, Developer communications, Fraud prevention |
| Address | No | | |
| Political or religious beliefs | Yes | Optional | App functionality, Personalization |
| Sexual orientation (who they want to meet) | Yes | Required | App functionality, Personalization |
| Race and ethnicity | No | | |
| Other personal info (date of birth, gender, job, education, height, languages, habits, children) | Yes | Required (date of birth, gender); the rest optional | App functionality, Personalization, Fraud prevention, Analytics (gender, with PostHog and consent) |
| User payment info | No (typed into Razorpay's own sheet) | | |
| Purchase history | Yes, if payments are on | Optional | App functionality |
| Other financial info, credit score | No | | |
| Health and fitness | No | | |
| Other in-app messages (chat) | Yes | Optional | App functionality, Fraud prevention |
| Emails, SMS or MMS | No (on Android the member may let the app read the one message with the sign-in code; only the code is sent, to check it) | | |
| Photos | Yes (profile photos, the verification selfie and any later one asked for) | Required | App functionality, Fraud prevention |
| Videos, audio, files, calendar, contacts, web history | No | | |
| App interactions | Yes, only with PostHog set and the member's consent | Optional | Analytics |
| Other user-generated content (prompts, answers, notes, feedback, reports) | Yes | Required (prompts and answers) | App functionality, Personalization, Fraud prevention |
| Other actions (yes or pass, bookings, check-ins, event places) | Yes | Required | App functionality, Personalization, Fraud prevention |
| In-app search history, installed apps | No | | |
| Crash logs and diagnostics | Yes, only with Sentry set | Optional. **CONFIRM** | App functionality |
| Device or other IDs (push token, Firebase installation ID) | Yes | Optional | App functionality |

Selfies are compared with the faces of banned accounts (by staff, and by Amazon Rekognition if you
switch it on), and one face picture of a banned account is kept while the ban stands, also after the
account is erased. It is covered by Photos above and by Fraud prevention; the privacy policy says it.

**CONFIRM**: if a build has no `POSTHOG_KEY`, `SENTRY_DSN` or Firebase settings, leave those rows out.
If you switch payments on, check Razorpay's own "Google data safety" page: its SDK records taps on the
screens it draws (app interactions).

Advertising: none, and the app removes the advertising id permission. If you start sending marketing
messages, add "Advertising or marketing" to Phone number first.
