# When something goes wrong

For whoever is on call. Members' safety comes before the service.

| Kind | Examples | Answer |
| --- | --- | --- |
| **Urgent** | someone in danger; data exposed; the whole of Mila down on an evening with dates | now |
| **Serious** | nobody can sign in; messages, payments or the weekly send broken | within the hour |
| **Other** | one screen or one member affected; a warning alert | the same day |

Data seen, taken or lost by someone who shouldn't have it: go to [breach.md](breach.md) now. Its
first deadline is 6 hours.

## The first 15 minutes

1. **Is anyone in danger?** Call **112**. Work the safety queue (`/admin/safety`) as the
   [staff guide](../staff-guide.md) says.
2. **Press Acknowledge** on the alert (`/admin`), so that others know you have it.
3. **See what is wrong:**

   ```sh
   sudo mila status
   sudo mila doctor
   sudo mila logs functions        # or auth, web, engine, db, caddy, cloudflared
   df -h /srv/mila
   ```

   The table in [production.md](production.md), section 10, goes from symptom to cause.
4. **Write down the time** and what you saw. Keep a running note.

## If the service is down and there are dates today

Check-ins and **Get help now** don't work while Mila is down, so ring or text the people on a date.
While the database answers, list them (`db` as in [production.md](production.md), section 5):

```sh
db "select to_char(s.starts_at at time zone 'Asia/Kolkata', 'DD Mon HH24:MI') as time,
      v.name as cafe, p.first_name, x.phone_e164 as phone
    from public.dates d
    join public.venue_slots s on s.id = d.slot_id
    join public.venues v on v.id = s.venue_id
    join public.introductions i on i.id = d.intro_id
    join public.profiles p on p.id in (i.a_id, i.b_id)
    join public.private_details x on x.user_id = p.id
    where d.status = 'booked'
      and s.starts_at between now() - interval '6 hours' and now() + interval '24 hours'
    order by s.starts_at, d.id"
```

Run it before any planned work too, and keep the list until you are back. If the database is down,
the cafés know the first names and times: ring them. Destroy the list afterwards.

A text to send by hand: "Mila is having trouble and check-ins aren't working. If you feel unsafe,
leave and call 112. Reply to this if you need us."

## Telling members

- **Maintenance** (`/admin/config`, `maintenance` and `maintenance_message`) shows a message in
  every app. It also hides the safety screens, so use it only when the app would do harm, and not
  while dates are under way.
- A few members: message them from their member page.
- An outage that changed someone's date or cost them money: refund from the payment, and write.

## Common cases

| Case | Do |
| --- | --- |
| A release broke something | `sudo mila update <previous tag>`; if the data is wrong too, restore the backup taken before the update ([production.md](production.md), sections 7 and 8) |
| Data lost or damaged | stop writes (`sudo mila down`), then `sudo mila restore --list` and section 7 of the production runbook |
| The PC is dead | restore on another PC (section 7), then point the tunnel or DNS at it |
| Sign-in texts flooded | `sms_cap_reached`: look for abuse in `mila logs functions`, then raise `sms_daily_cap` |
| Payments wrong | switch **Payments enabled** off on `/admin/config`, then compare `/admin/payments` with Razorpay |
| A staff account misused | remove the role on `/admin/staff`, then [breach.md](breach.md) if any member's data was opened |

## Afterwards

Within three days, write what happened: when it started, how it was noticed, what was done, what
it cost members, and the one or two changes that stop it happening again. Tell anyone owed an
apology. A cyber incident (an intrusion, a leak, a flood meant to take you down) is also reported to
CERT-In within 6 hours: see [breach.md](breach.md).
