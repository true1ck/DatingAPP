# A breach of members' data

A breach is any time personal data is seen, taken, changed or lost by someone who should not have
been able to: a leaked key or backup, a stolen PC or laptop, a staff account misused, one member
able to read another's data, a message sent to the wrong person.

**The clock starts when anyone who works for Mila notices**, not when it is confirmed. One person
runs the response: the owner, or whoever the owner has named for when they can't be reached. Have
your lawyer read this page before launch, and note their number here in your own copy.

| By when | What | Who is told |
| --- | --- | --- |
| At once | Stop it, keep the evidence, write down the time | the owner |
| Within **6 hours** | Report the cyber incident | CERT-In, `incident@cert-in.org.in` |
| Without delay | First intimation: what happened, how big, when, where, likely impact | Data Protection Board of India |
| Without delay | What happened, what it means for them, what to do | every affected member: app, text, email |
| Within **72 hours** | The detailed report | Data Protection Board of India |

The CERT-In deadline is from its directions of April 2022, the Board's from the DPDP Rules, 2025.
Parts of those rules apply only from 2027: ask your lawyer what binds you on the day, and report
even if it doesn't yet. The privacy policy already promises to tell members and the Board.

## 1. Stop it

Do what applies, and write down each step with its time.

- A staff account: remove the role on `/admin/staff`, or reset their authenticator there.
- A vendor key (SMS, email, payments, storage, AI): make a new one at the vendor, delete the old,
  enter it with `sudo mila config set <KEY>`.
- A member's session or phone: suspend them on their member page. To sign every member out:
  `db "delete from auth.sessions"` (`db` as in [production.md](production.md), section 5). Tokens
  already issued last up to an hour.
- A hole in the app or the server: install the fix (`sudo mila update`), or take Mila offline
  (`sudo mila down`). Offline also stops safety check-ins: see [incident.md](incident.md) first.
- The server or `/etc/mila/.env` was read: treat every key in it as known. Change each vendor's key,
  and the database and signing keys with whoever runs the server. There is no command for those.

## 2. Keep the evidence

```sh
sudo mila backup --dump
sudo mila logs archive
sudo tar -C /srv/mila -czf /root/incident-$(date +%F).tar.gz logs caddy/data/log
```

Copy that file off the PC. Don't delete or "tidy" anything. Logs are kept 400 days
([production.md](production.md), "Logs"); staff actions are in the audit log.

## 3. Report it

**CERT-In** (within 6 hours): what happened, when it was noticed, what is affected, what you have
done, and a contact. Their form is on cert-in.org.in.

**Data Protection Board** (without delay): the nature and extent of the breach, when and where it
happened, and the likely impact. Within 72 hours, add: what led to it, what you have done and will
do, who caused it if known, what stops it happening again, and how and when members were told.

Police, if it was a crime. Razorpay, if payments are involved.

## 4. Tell the members

On the staff site, open **Breach notice** (`/admin/breach`, owners only). It puts your message in
each member's app with a notification, texts them, and emails those who gave an address. It goes at
once, whatever the hour and whatever they have switched off.

1. Write the message. It needs all five of these, in plain words:

   > On [date and time] [what happened]. It involved [which data] of [whom].
   > What it may mean for you: [for example, someone may call pretending to be Mila].
   > What we have done: [stopped it, reported it, and so on].
   > What you can do: [for example, don't share codes; we never ask for them].
   > To ask us anything, reply in the app under You, Help, or use the address below.

   The privacy contact's address is added under it. Don't name the other people involved, and don't
   put ID numbers in it. The title and the start of the message can show on a lock screen.
2. Choose **Every member**, or **Only the members in a list**: phone numbers, email addresses or
   account ids, one to a line. To list the ids of a group, for example one city or those who joined
   before a date:

   ```sh
   db "select id from public.profiles where city_code = 'blr'"
   db "select id from public.profiles where created_at < '2027-03-01'"
   ```

3. Press **See who it reaches**. Check the numbers and any warning, read the message as they will,
   then **Send**.
4. The page shows how far it got. Texts and notifications go within minutes, emails at 15 a minute.
   If texts or emails failed (the vendor was down, no balance, no template), put that right and
   press **Send the failed ones again**. The delivery figures are kept for 90 days: copy them into
   your report. What was sent, to how many and by whom stays in the audit log.

**Before any of this can work**, and so before launch: the text `breach_notice` must be registered
with your SMS provider and its id set (`sudo mila config set SMS_TEMPLATE_BREACH_NOTICE`; the
wording to register is in the database, as in [production.md](production.md), "Text messages").
The text is fixed and says to read the message in the app. Keep the MSG91 balance high enough to
text every member once.

**Who it does not reach.** Accounts already erased: nothing is left to reach them by. Café partners,
event hosts and staff: write to them yourself. Banned and closed accounts can't open the app: the
text and the email are what they get, so say in an email reply or a call what the app would.

To try it, send to a list holding only your own member account's number. Test accounts are left out
on a real server.

## 5. Afterwards

Write up within a week: the timeline, the cause, who was affected, what was reported and when, and
what has changed. Keep it with the reports you sent. Fix the cause, add a test for it, and update
this page with what you wished it had said.
