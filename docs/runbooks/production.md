# Production on one PC

`deploy/` runs the whole of Mila on one Linux PC: the database, sign-in, file storage, the edge
functions, the matching engine, the staff and partner website, the app's web client (at `/app/`)
and the proxy in front of them. The `mila` command installs, checks, updates and
backs it up.

**What one PC means.** A power cut, a broken disk or a dropped line takes Mila offline, safety
check-ins included. Use an outside uptime monitor that reaches a person's phone, and move to a
cloud server (backup, then restore there) when members depend on it.

## 1. What you need

- A PC for this alone: 16 GB RAM (8 is the floor), 4 cores, 256 GB SSD or more, wired network,
  ideally a small UPS. Ubuntu Server 24.04 LTS installed directly on it (not Windows, not WSL).
- A domain, for example `mila.example.in`. The website is there and the API on
  `api.mila.example.in`. **Choose once**: the address is compiled into the apps.
- A second place for backups: another machine, or any S3-compatible bucket.
- The accounts below. Setup needs only the domain, your email address and, for a tunnel, its token.
  The rest can be added later, and until then that feature says it isn't available.

| Account | Settings | Without it |
| --- | --- | --- |
| Your business's details for the legal pages | `LEGAL_*`, the grievance, privacy and support contacts | setup stops: the website is not published with blanks |
| MSG91 with DLT registration (takes days to weeks) | `MSG91_AUTH_KEY`, `MSG91_OTP_TEMPLATE_ID`, `SMS_TEMPLATE_*` (section 5) | nobody real can sign in |
| Any SMTP sender | `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASS`, `SMTP_ADMIN_EMAIL` | staff and partners can't sign in to the website |
| Alert webhook (Slack or similar) | `ALERT_WEBHOOK_URL` | nobody hears when something breaks |
| On-call phone and inbox | `ONCALL_PHONES`, `MSG91_ALERT_TEMPLATE_ID`, `ONCALL_EMAILS` | alerts reach only the webhook |
| Resend, with a verified sender domain | `RESEND_API_KEY`, `EMAIL_FROM` | no receipts and no alert email |
| Firebase project (free) | `FCM_SERVICE_ACCOUNT` | members get no push notifications |
| Off-site storage | `BACKUP_OFFSITE`, `BACKUP_S3_ACCESS_KEY_ID`, `BACKUP_S3_SECRET_ACCESS_KEY` | theft or fire loses everything |
| Uptime monitor (free tiers exist) | none | members notice an outage first |
| OpenAI | `OPENAI_API_KEY` | written answers don't count in matching |
| Anthropic | `ANTHROPIC_API_KEY`, `NOTE_MODEL` | introduction notes come from the template |
| AWS Rekognition | `PHOTO_MODERATION`, `AWS_*` | staff check every photo |
| Razorpay | `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET` | no date pass: the apps never mention money |
| Cashfree | `CASHFREE_*` | identity checks stay manual |

## 2. Prepare Ubuntu

In the installer, choose to encrypt the disk. It then asks for the passphrase at every start, so a
PC that reboots alone waits for you. Unlocking by the machine's security chip
(`systemd-cryptenroll`) avoids that, at the price that whoever takes the whole PC can start it.
In the BIOS, turn on "power on after power loss".

```sh
sudo apt update && sudo apt full-upgrade -y
sudo apt install -y git curl openssl ca-certificates ufw unattended-upgrades
sudo dpkg-reconfigure -plow unattended-upgrades
printf 'Unattended-Upgrade::Automatic-Reboot "true";\nUnattended-Upgrade::Automatic-Reboot-Time "04:30";\n' |
  sudo tee /etc/apt/apt.conf.d/52mila
sudo systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target
timedatectl   # "System clock synchronized: yes"
```

Firewall. Allow SSH from your own network (change the range to match yours), then turn it on:

```sh
sudo ufw default deny incoming
sudo ufw allow from 192.168.0.0/16 to any port 22 proto tcp
sudo ufw enable
```

Ports that Docker publishes bypass `ufw`. Mila publishes only its proxy, only in public mode, and
`mila doctor` fails if anything else is reachable.

Docker, from Docker's own repository:

```sh
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] \
https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" |
  sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
sudo apt update
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
```

## 3. How the internet reaches the PC

### Tunnel (recommended, and the only choice behind CGNAT)

No open ports. Your domain's DNS moves to Cloudflare, and Cloudflare can read the traffic that
passes through it, so name it as a processor in the privacy notice.

1. Add the domain to a Cloudflare account and switch its nameservers as Cloudflare tells you.
2. In Zero Trust, create a **tunnel** of the cloudflared kind and copy its token.
3. Give the tunnel two public hostnames, `mila.example.in` and `api.mila.example.in`, both with the
   service `http://caddy:8080`.
4. For the API hostname, turn off caching and "Browser Integrity Check".

### Public address

The router's internet address must be your public one; if it isn't (common on home broadband),
use the tunnel.

1. A records for `mila.example.in` and `api.mila.example.in` pointing to your public address. It
   must not change.
2. Forward TCP 80 and 443 and UDP 443 to the PC.

Certificates are obtained and renewed automatically.

## 4. Install

```sh
sudo git clone <this repository's URL> /opt/mila
cd /opt/mila
sudo ./deploy/mila setup
```

Setup asks a few questions (keys are typed unseen), generates every secret, and prints the
**backup password**. Write it down and keep it away from this PC: without it no backup can be
opened. The first run downloads and builds for a while. It then creates the database, starts
everything, makes your owner account, installs the timers (hourly backup, a health check each
minute, a weekly restore test), takes a backup, proves it restores, and runs `mila doctor`.

For push notifications setup asks for the path of the Firebase service account file: in the
Firebase console, Project settings, Service accounts, "Generate new private key". Copy that file
to the PC, give its full path, and delete the file afterwards.

The website's privacy, terms and safety pages are drafts with blanks: the business's legal name
and address, the court city, where data is kept, who checks identities and photos, and the
grievance, privacy and support contacts. Setup asks for each and stops while one is empty. For a
private test that nobody else will use, `sudo mila setup --allow-legal-blanks` publishes them as
they are, says so loudly, and `mila doctor` fails until they are filled. Don't use `'` in any
answer (write `’`).

It is safe to run again; secrets and answers are kept. To change the domain or the mode, edit
`/etc/mila/.env` (`MILA_DOMAIN`, `MILA_API_DOMAIN`, `MILA_MODE`, `TUNNEL_TOKEN`) and run
`sudo mila setup`. Don't change the domain once an app is published.

Everything lives in two places:

- `/etc/mila/.env`: all settings and secrets, readable by root only. Never copy it anywhere
  except into the encrypted backup (which already happens).
- `/srv/mila/`: database, stored files, certificates, local backups.

## 5. After the install

```sh
sudo mila doctor
```

`FAIL` must be fixed. `WARN` is a feature that is still switched off, or something to do.

**Add vendor keys.** The value is typed unseen and the affected services restart:

```sh
sudo mila config set MSG91_AUTH_KEY
sudo mila config set SMTP_HOST
sudo mila config set RESEND_API_KEY
sudo mila config set FCM_SERVICE_ACCOUNT     # asks for the path of the .json file
```

**Other text messages.** Besides the sign-in code and the on-call alert, each of these needs its
own template approved on the DLT platform: `account_closed_age`, `account_erase_notice`,
`action_needed`, `booking_due`, `call_missed`, `checkin_due`, `checkin_followup`, `date_answer`,
`date_cancelled`, `date_changed`, `date_set`, `event_cancelled`, `intro_waiting`,
`message_waiting`, `pick_time`, `profile_approved`, `verification_failed`, `verified`,
`waitlist_admitted`. Until a template's id is set that text is
not sent, and `mila doctor` names it. Members whose phone takes no push (every iPhone, which uses
the web app) rely on `intro_waiting`, `pick_time`, `booking_due`, `date_set`, `date_answer`,
`message_waiting`, `action_needed` and `call_missed` to hear about introductions, dates and
messages, so register those before inviting anyone.

Some templates have variables. Register each under this name (MSG91: `##deadline##`,
`##time##`, `##place##`); a time is such as "today 8:30 PM" or "Saturday 8:30 PM", and each
value is at most 30 characters:

| template | variable | what it is |
| --- | --- | --- |
| `booking_due` | `deadline` | by when a held date time has to be confirmed or paid for |
| `date_answer` | `deadline` | by when to say how a date went |
| `date_set` | `time`, `place` | when the confirmed date is, and the café |
| `date_changed` | `time` | the date time a café can no longer host |
| `date_cancelled` | `time` | the date that was cancelled |

Read the wording to register, then enter each id (setup also asks):

```sh
db() { sudo docker exec mila-prod-db-1 psql -U postgres -h 127.0.0.1 -c "$1"; }
db "select kind, body from public.notification_templates where channel = 'sms' order by kind"
sudo mila config set SMS_TEMPLATE_CHECKIN_DUE    # SMS_TEMPLATE_<KIND>, one for each
```

The alert template (`MSG91_ALERT_TEMPLATE_ID`) has one variable, `kind`.

**Identity checks.** By default a new member takes a live selfie and then waits for a video call
from your staff, who record the result on the staff site under `/admin/verification`; someone has
to make those calls every day. `VERIFICATION_PROVIDER` set to `cashfree` (with
`CASHFREE_CLIENT_ID` and `CASHFREE_CLIENT_SECRET`) checks by itself through DigiLocker, but has
never been tried against Cashfree: try it with `CASHFREE_ENV` set to `sandbox` first. Set these
with `sudo mila config set <KEY>`; to go back to calls, set it to `manual`.

**Cafés.** Dates are booked at cafés and times that an owner adds on the staff site, under
`/admin/venues`. Until a city has a café with free times, a mutual yes there has nothing to book.
Give each café a contact email, or link it to its partner account: it is how the café hears that a
date is booked or cancelled, and linked partners also see their times in the portal and can say they
can't host one. A booking at a café with neither raises an alert, so someone can ring them.

**Sign-in texts.** Every code is a paid text, so there are limits. The first three are settings
under `/admin/config`:

| Limit | Default | Why that figure |
| --- | --- | --- |
| `sms_daily_cap`: texts in a day | 500 | It is what bounds the bill: new numbers get at most their part of it, and no more than twice as many codes can be asked for in all. Members stay signed in, so most texts are sign-ups |
| `sms_member_share_percent`: of those, kept for numbers that already have an account | 30 | Once 350 codes have been asked for in a day, only numbers with an account are texted, so a rush of new ones can't stop members signing in |
| `sms_ip_hourly_cap`: texts to one network address in an hour | 100 | An event of 60 or 70 people on one Wi-Fi, some asking twice |
| Codes to one number | 5 an hour | |
| Codes asked for, and typed, from one address (`deploy/compose.yml`) | 150 in five minutes, 30 at once | Stays above the hourly figure |

Nobody who asks for a code is told whose number it is. A blocked number, and a new number once
new numbers' part is used, are told a code was sent and get none; the code screens then say to try
later or write to you. Every request counts towards the limits, texted or not.

You are warned (`sms_cap_near`, `sms_ip_near`) at half of the new numbers' part and half of one
address's hour. `sms_newcomers_full` means new numbers are getting no text, `sms_cap_reached` that
the day's texts have reached the limit, or that nobody can ask any more. Before a launch or a large
event, raise `sms_daily_cap` to cover everyone you expect, and put the MSG91 balance to match.

**Live updates.** The server takes 5,000 live connections at once, with 500 new subscriptions and
2,500 changes a second (`deploy/compose.yml`). In a test, 5,000 idle connections with three
subscriptions each took Realtime about 1 GB, the proxy 0.6 GB and the gateway 0.45 GB; each of
the three has memory to spare over that. One network address may open 120 connections a minute
and 600 in half an hour, and a connection is closed after half an hour (`deploy/caddy/Caddyfile`).
The apps reconnect by themselves, and an open chat reads every few seconds while it can't.

**Matching memory.** The weekly run holds every pair of members of a city in memory. Setup sets
`ENGINE_MEM_LIMIT` from the PC's memory: 4g with 16 GB, 2g with 8 GB. Measured peaks for one
city were 0.6 GB at 2,000 members, 1.0 GB at 3,000, 2.5 GB at 5,000 and 3.5 GB at 6,000. A run
that fails, or is stopped for using too much, raises `match_run_failed` within minutes;
`match_run_slow` means one has run for an hour, and `match_run_missing` that there is no weekly
run by Wednesday 23:30 IST. To give it more, edit `ENGINE_MEM_LIMIT` in `/etc/mila/.env` and run
`sudo mila up` (`sudo mila setup` sets it from the PC's memory again).

**The date pass (off).** Nothing mentions money until you switch it on. Setup asks for
`RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET` and `RAZORPAY_WEBHOOK_SECRET`; once you have the account
you can also set each with `sudo mila config set`. In the Razorpay dashboard add a webhook with
that same secret for
`https://api.mila.example.in/functions/v1/razorpay-webhook` and the events `payment.authorized`,
`payment.captured`, `payment.failed`, `order.paid`, `refund.created`, `refund.processed` and
`refund.failed`. Then:

```sh
db "update public.app_config set value = 'true' where key = 'payments_enabled'"
```

The apps show it within five minutes. This has only been tried against a stand-in.

**A second opinion on chat messages (off).** The scam rules in the database always run. A model can
also be asked to queue suspicious messages for a person; the words are sent without names or ids.
Name that processor in the consent notice first. Then set the key and a model id, and switch it on:

```sh
sudo mila config set ANTHROPIC_API_KEY
sudo mila config set CHAT_SCREEN_MODEL
db "update public.app_config set value = 'true' where key = 'chat_ai_screening'"
```

**Sign in.** With SMTP set, open `https://mila.example.in/login` and enter the owner's email
address. Add colleagues on the staff site under `/admin/staff` (the invitation is sent through
Resend), or with `sudo mila staff add person@example.com reviewer` (roles: owner, reviewer,
safety, support, analyst). Whoever is on call for safety works from `/admin/safety`. `mila staff link <email>` prints a one-time link for handing
over in person; it says so if the release's website can't accept such links yet. On a real install
staff also need a second factor: nothing on the staff site works until the person has added an
authenticator app at `https://mila.example.in/admin/mfa` and typed its code.

**Legal pages and downloads.** These are built into the website, so change them with
`sudo mila config set <KEY>`, which rebuilds it. The pages say "Draft" until a lawyer has approved
the texts and you set `LEGAL_APPROVED` to `yes`. To offer the Android app from your own site, set
`ANDROID_APK_URL`, `ANDROID_APK_VERSION`, `ANDROID_APK_SIZE` (bytes) and `ANDROID_APK_SHA256`. For
links that open the app, set `ANDROID_PACKAGE`, `ANDROID_CERT_SHA256` and `APPLE_APP_ID`
(`TEAMID.bundle.id`). Anything unset is not shown.

**Alerts.** Problems are recorded in the database and sent to the webhook, the on-call phones and
the on-call inbox within a minute. A serious one (`p0`) repeats every five minutes until staff
acknowledge it, twelve times at most. If the database or the functions are down, the health check
writes to the webhook itself, so set a webhook even if you use phones. Among what is watched: a
filling disk, a missing backup, a PC that has stopped reporting, scheduled jobs that fail or stop,
and messages or sign-in codes that don't go out.

**Watch it from outside.** Point the uptime monitor at
`https://api.mila.example.in/functions/v1/healthz` and `https://mila.example.in/healthz`, and have
it call or message the person on call. Then `sudo mila doctor --alert` and check that the test
alert arrives.

**Open a city.** Weekly introductions are off until you open the city:

```sh
sudo docker exec mila-prod-db-1 psql -U postgres -h 127.0.0.1 \
  -c "update public.cities set weekly_matching_open = true where code = 'blr'"
```

**The apps.** Phone apps are built elsewhere (see `apps/mobile`) and need the API address,
`https://api.mila.example.in`, and `SUPABASE_PUBLISHABLE_KEY` from `/etc/mila/.env`. Both are
public values. No other value from that file ever goes into an app.

## 6. Trying it with test members

Test members use `+9100` numbers, which no person holds.

```sh
sudo mila seed-test --city blr --count 8   # complete members; prints codes for up to three
sudo mila test-login add +910000000099 7   # or one fixed code, here for 7 days
sudo mila test-login off                   # remove every fixed code
sudo mila purge-test                       # delete the test members and everything of theirs
```

Test members only ever meet test members. Once the city is open (section 5), match them with each
other, then review and send the run on the staff site:

```sh
sudo docker exec mila-prod-engine-1 python -m mila_engine.run --city blr --kind manual --test
```

`seed-test` refuses on a real install if a release can't keep the two apart. The fixed codes are the only way to sign in before SMS works, and can be given to an app
store's reviewer.

## 7. Backups and restore

Every hour: a consistent copy of the database (with the key that opens its stored secrets), the
stored files and the settings, encrypted, to `/srv/mila/backups` and to `BACKUP_OFFSITE`. Once a
day a plain database dump goes in too. Kept: 48 hourly, 14 daily, 4 weekly, so a deleted account
leaves the backups within about a month; say so in the privacy notice. Each week the newest
backup is restored into a throwaway database to prove that it works.

Set the off-site copy early, either a folder (a disk or share mounted from another machine) or a
bucket:

```sh
sudo mila config set BACKUP_OFFSITE          # s3:https://<endpoint>/<bucket>
sudo mila config set BACKUP_S3_ACCESS_KEY_ID
sudo mila config set BACKUP_S3_SECRET_ACCESS_KEY
sudo mila backup --dump
```

**On the same PC** (to undo damage):

```sh
sudo mila restore --list
sudo mila restore <snapshot id> --replace    # the current data is moved aside, not deleted
```

**On a new PC**: do sections 2 and 4 up to the clone, then, from a folder:

```sh
sudo /opt/mila/deploy/mila restore --from /path/to/backups
```

or from a bucket, keeping the keys out of the shell history:

```sh
sudo -i
read -rsp "Access key id: " AWS_ACCESS_KEY_ID; echo
read -rsp "Secret key: " AWS_SECRET_ACCESS_KEY; echo
export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY
/opt/mila/deploy/mila restore --from s3:https://<endpoint>/<bucket>
```

It asks for the backup password, brings back the settings and data, shows what it found and asks
before going live. Then run `sudo mila doctor`, and point the tunnel or
DNS at the new PC. Stop the old one first: two copies must never run at once.

A restore also brings the database up to the installed release, and keeps erased accounts
erased: it takes their records from the database it replaces and from the newest backup, closes any
account that came back, and the nightly erasure removes it again. If the PC is lost, an erasure
made after the last backup is on no record: go by what people asked for. Payments and refunds made
after the restored backup are missing from the data too: compare `/admin/payments` with the
Razorpay dashboard.

## 8. Updates

Check monthly, and apply security fixes within a week.

```sh
sudo mila update          # or: sudo mila update <tag>
```

It backs up, fetches the new release, builds, applies new database migrations, restarts one
service at a time and runs `doctor`. If that fails it goes back to the previous release. Database
migrations are not undone: if the old release then misbehaves, restore the backup taken just
before (`mila restore --list`). Don't edit files in `/opt/mila`; `update` refuses if you have.

The versions of everything Mila runs are pinned in `deploy/versions.lock` and change only with a
release.

## 9. Day to day

| Command | Does |
| --- | --- |
| `sudo mila status` | what is running, waiting migrations |
| `sudo mila logs <service> -f` | follow a service: `functions`, `auth`, `web`, `engine`, `db`, `caddy`, `cloudflared` |
| `sudo mila down`, `sudo mila up` | stop and start everything |
| `sudo mila studio on` | database browser on the PC only; from your computer `ssh -L 3001:localhost:3001 <pc>`, then `http://localhost:3001`. It has full access: `mila studio off` when done |
| `sudo mila doctor` | check the whole install |

A service that becomes unhealthy is restarted automatically, three times an hour at most; then
you get an alert. The proxy keeps an access log for 14 days, without query strings or headers.

### A member has a new phone number

There is no screen for this on purpose. Sign-in is the number, so whoever can change it can take
the account; it stays a step for the person who runs the server.

1. On a video call, check it is them: their face against their photos, and the name and date of
   birth on their ID against "Identity on record" on their member page.
2. Ring the old number first. If someone else answers and says it is theirs, stop.
3. Change it, sign them out everywhere and drop their old phones, in one transaction (`db` as in
   section 5; numbers without `+` for `auth.users`):

   ```sh
   db "begin;
       set local mila.allow_phone_change = 'on';
       update auth.users set phone = '91XXXXXXXXXX' where phone = '91YYYYYYYYYY';
       delete from auth.sessions where user_id = (select id from auth.users where phone = '91XXXXXXXXXX');
       delete from public.devices where user_id = (select id from auth.users where phone = '91XXXXXXXXXX');
       insert into public.audit_log (actor_kind, action, target_type, target_id)
         select 'system', 'phone_changed', 'profile', id::text from auth.users where phone = '91XXXXXXXXXX';
       commit;"
   ```

   The member's record of the number follows by itself. A number that already has an account is
   refused.
4. Tell them on both numbers that it is done.

A member who was refused as under 21 by mistake doesn't need this: an owner lifts the block on
`/admin/safety/bans`.

## 10. When something is wrong

| Symptom | Look at |
| --- | --- |
| Sign-in codes don't arrive | `mila logs functions`, search for `sms_failed`; MSG91 balance, template and DLT status |
| Website unreachable (tunnel) | `mila logs cloudflared`; the token; both public hostnames pointing to `http://caddy:8080` |
| Certificate errors (public) | DNS records, ports 80 and 443, `mila logs caddy` |
| A service keeps restarting | `mila status`, `mila logs <service>`; disk space with `df -h /srv/mila` |
| No recent backup | `systemctl list-timers 'mila-*'`, `journalctl -u mila-backup` |
| Staff get no sign-in mail | the `SMTP_*` settings, `mila logs auth` |
| Someone lost their authenticator app | after checking it is really them: `db "delete from auth.mfa_factors where user_id = (select id from auth.users where email = '<email>')"` (`db` as in section 5); they add it again at `/admin/mfa` |
| "Too many wrong codes" | five wrong codes lock a number or address for 15 minutes; it clears by itself |
| No sign-in codes for anyone, and an `sms_cap_reached` alert | code requests reached twice `sms_daily_cap` (1,000 by default). Look in `mila logs functions` for abuse first, then raise `sms_daily_cap` on `/admin/config` |
| New numbers get no code but members do, and an `sms_newcomers_full` alert | new numbers have used their part of the day. Check for abuse, then raise `sms_daily_cap` |
| One person gets no code and the screen says it was sent | their number may be blocked (`/admin/safety/bans`), or new numbers' part of the day is used; otherwise `mila logs functions`, search for `sms_failed` |
| Codes refused at an event, after an `sms_ip_near` alert | one Wi-Fi reached its hour's limit: raise `sms_ip_hourly_cap` for the day, or ask people to use mobile data |
| A `match_run_failed` or `match_run_missing` alert | `mila logs engine`; if the engine ran out of memory, raise `ENGINE_MEM_LIMIT` (section 5). Then start the week's run on `/admin/matches` |
| "Too many tries" on invite codes | the proxy allows 20 code checks and 30 code pages a minute from one address; people behind the same mobile network share it. It clears within a minute |
| No push notifications | `mila doctor`; `mila logs functions`, search for `fcm` |
| Alerts don't arrive | `sudo mila doctor --alert`; `mila logs functions`, search for `ops` |
| Lost the backup password | while the PC works: `sudo grep BACKUP_PASSWORD /etc/mila/.env`. Without both, the backups are unreadable |

## 11. Known limits

- Someone who isn't signed in can see that messages, dates or introductions are changing, never
  what or whose. Closing that needs private channels and an app change.
- The public web pages come from one Node process, about 175 requests a second in a load test. A
  widely shared link could pass that; a second `web` replica or static legal pages would raise it.
- Limits at the front door count by network address, not by person: many people behind one mobile
  network address share them.

## 12. Check these yourself before inviting anyone

Nothing below can be tested without your own accounts and hardware.

- [ ] A new person gets through the identity check: someone picks them up in `/admin/verification`
      and calls them
- [ ] Both addresses open with a valid certificate from a phone on mobile data
- [ ] If you sell the date pass: pay for a date and cancel it, with Razorpay test keys and then
      live ones, and see the refund arrive
- [ ] A sign-in code arrives on Jio, Airtel and Vi numbers
- [ ] A staff sign-in email arrives (not in spam)
- [ ] A push notification arrives on an Android phone
- [ ] The test alert and an uptime alert reach the on-call person
- [ ] A restore on a second machine from the off-site copy works
- [ ] After pulling the power plug, Mila comes back by itself (or you know it waits for the disk passphrase)
- [ ] A lawyer has approved the consent notice, privacy, terms and safety texts; `LEGAL_APPROVED` is `yes`
- [ ] The grievance officer's details are real and the inbox is read
