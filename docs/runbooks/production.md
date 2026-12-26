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
- A second place for backups: another disk or machine, or any S3-compatible bucket.
- The accounts below. Setup needs only the domain, your email address, the legal details and, for
  a tunnel, its token. The rest can be added later, and until then that feature does not work.

| Account | Settings | Without it |
| --- | --- | --- |
| Your business's details for the legal pages | `LEGAL_*`, the grievance, privacy and support contacts | setup stops: the website is not published with blanks |
| MSG91 with DLT registration (takes days to weeks) | `MSG91_AUTH_KEY`, `MSG91_OTP_TEMPLATE_ID`, `SMS_TEMPLATE_*` (section 5) | nobody real can sign in |
| Any SMTP sender | `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASS`, `SMTP_ADMIN_EMAIL` | no sign-in mail for staff and partners (only `mila staff link`) |
| Alert webhook (Slack or similar) | `ALERT_WEBHOOK_URL` | nobody hears when something breaks |
| On-call phone and inbox | `ONCALL_PHONES`, `MSG91_ALERT_TEMPLATE_ID`, `ONCALL_EMAILS` | alerts reach only the webhook |
| Resend, with a verified sender domain | `RESEND_API_KEY`, `EMAIL_FROM` | no receipts or other member email, and no alert email |
| Firebase project (free) | `FCM_SERVICE_ACCOUNT` | members get no push notifications |
| Off-site storage | `BACKUP_OFFSITE`, `BACKUP_S3_ACCESS_KEY_ID`, `BACKUP_S3_SECRET_ACCESS_KEY` | theft or fire loses everything |
| Uptime monitor (free tiers exist) | none | members notice an outage first |
| OpenAI | `OPENAI_API_KEY` | written answers don't count in matching |
| Anthropic | `ANTHROPIC_API_KEY`, `NOTE_MODEL` | introduction notes come from the template |
| AWS Rekognition | `PHOTO_MODERATION`, `AWS_*` | staff check every photo, and compare selfies with banned accounts' faces by eye |
| Razorpay | `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET` | no date pass: the apps never mention money |
| Cashfree | `CASHFREE_*` | identity checks stay manual |
| A Google Maps Platform key with the Routes API, or an Ola Maps key | `GOOGLE_ROUTES_API_KEY` or `OLA_MAPS_API_KEY` | travel times are straight-line guesses |
| Sentry | `SENTRY_DSN` (website, server, engine), `APP_SENTRY_DSN` (the web app) | errors are only in the logs |

## The first day, in order

Do these from top to bottom. `mila.example.in` stands for your domain.

**Some days before**, because the approvals take time:

1. Get the domain, and choose between the tunnel and a public address (section 3).
2. Register with MSG91 and the DLT platform: the sign-in code, the on-call alert, and the text
   messages in section 5 ("Text messages"). Until the sign-in code's template is approved, nobody
   real can sign in.
3. Have a mail account that can send the sign-in links. Any SMTP sender does. With Gmail: host
   `smtp.gmail.com`, port `587`, your address as the user and the sender, and an "app password".
4. Have a second disk or a network share mounted, or a bucket, for the off-site backup.
5. Write down the details for the legal pages (section 4).

**On the day:**

6. Prepare Ubuntu (section 2) and the tunnel or the DNS records (section 3).
7. Get the code and run setup (section 4). Write the backup password down.
8. Run `sudo mila doctor`. Fix every `FAIL`.
9. Sign in: open `https://mila.example.in/login`, type your email address and open the link in the
   mail. (Setup and `mila doctor` try your mail server by sending you such a link: the newest one
   works.) With no mail server yet, `sudo mila staff link you@example.in` prints a link instead.
   Then add an authenticator app at `https://mila.example.in/admin/mfa`; the staff site does nothing
   without it.
10. Enter the text message template ids you did not give to setup (section 5).
11. Add cafés under `/admin/venues`: **Add a café**, then on its page **Add weekly times**. Without
    them two people who both say yes have nothing to book.
12. Open the city, under `/admin/config`: **Change Bengaluru**, tick **Open to members**, then
    **Save Bengaluru**. Leave **Weekly introductions** off until the city has enough members
    (section 12); until then introduce people by hand or through events.
13. Get the first members. They open `https://mila.example.in/app/` (or the Android app) and sign up
    with their phone number; invites need a member, so the first ones come this way or with a
    partner's code. In an open city women and non-binary people are let in at once, and men as long
    as they are no more than the share of members set on `/admin/config` (60%). To let a man in
    sooner, press **Let them in** on `/admin/waitlist`; if the page says nothing told him, ring him.
14. Each new member takes a selfie. Call them by video and record the result under
    `/admin/verification`. When they have filled in their profile, approve it under
    `/admin/review`.
15. Members can now invite friends (**You**, **Invites**), who skip the waiting list.
16. Once the city has about 150 women and 150 men ready, tick **Weekly introductions** (the page
    first says how many there are). From then on introductions go out on the day and at the time
    set on `/admin/config`, Thursday at 20:00 India time as they come. They are made by themselves from 21 hours before (Wednesday 23:00), or when
    you press **Run this week's matching** on `/admin/matches`. Review them there until 30 minutes
    before they go out (19:30); the approved ones go out at the set time.
17. Before you invite people you don't know, go through section 12.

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
passes through it: in tunnel mode the privacy notice, in the app and on the website, names it.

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

If the repository is private, first give the PC its own read-only key. Make it as `root`, because
`sudo mila update` fetches the new releases as `root` with the same key:

```sh
sudo ssh-keygen -t ed25519 -N '' -f /root/.ssh/id_ed25519
sudo cat /root/.ssh/id_ed25519.pub
```

On GitHub, open the repository's **Settings**, **Deploy keys**, **Add deploy key**, paste the line
that was printed and leave write access off. Then clone with
`sudo git clone git@github.com:<owner>/<repository>.git /opt/mila` (GitHub's fingerprint, asked
about once, is published in its documentation).

Setup asks a few questions, checks each answer as you type it (keys and passwords are not shown),
generates every secret, and prints the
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

It is safe to run again (`sudo mila setup` from then on); secrets and answers are kept, and a
question you skipped is not asked again. If it stops half way (a lost connection, say), run it
again. To change the domain or the mode, edit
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

`FAIL` must be fixed. `WARN` is a feature that is still switched off, or something to do. With a
mail server set, `doctor` sends a sign-in link to `OWNER_EMAIL`, because a wrong password or a
refused sender only shows when a mail is tried; `config set SMTP_...` does the same.

**Add vendor keys and other settings.** The affected services restart. Keys and passwords are not
shown while you type them. A value that can't be right is turned down at once, and if Mila does not
start with a new one, the old one is put back. An empty line clears a setting.

```sh
sudo mila config set MSG91_AUTH_KEY
sudo mila config set SMTP_HOST          # the mail server's name, e.g. smtp.gmail.com
sudo mila config set SMTP_PORT          # usually 587
sudo mila config set SMTP_USER
sudo mila config set SMTP_PASS
sudo mila config set SMTP_ADMIN_EMAIL   # the address the mail comes from
sudo mila config set RESEND_API_KEY
sudo mila config set FCM_SERVICE_ACCOUNT     # asks for the path of the .json file
```

**Text messages.** Besides the sign-in code and the on-call alert, each of the texts below needs
its own template approved on the DLT platform. Until a template's id is set that text is not sent,
and `mila doctor` names it. Members whose phone takes no push (every iPhone, which uses the web
app) hear by text only, so register all of them before inviting anyone:

- joining: `waitlist_admitted`, `verified`, `verification_failed`, `profile_approved`,
  `signup_refused_age`;
- introductions, dates and messages: `intro_waiting`, `pick_time`, `booking_due`, `date_set`,
  `date_answer`, `date_review`, `message_waiting`, `action_needed`, `call_missed`;
- a change of plan, or a safety check: `date_changed`, `date_cancelled`, `event_cancelled`,
  `checkin_due`, `checkin_followup`;
- the account: `account_closed_age`, `account_erase_notice`;
- a breach of members' data: `breach_notice`. Register it now, not on the day
  ([breach.md](breach.md)).

Some templates have variables. Register each under this name (MSG91: `##deadline##`,
`##time##`, `##place##`); a time is such as "today 8:30 PM", "tomorrow 8:30 PM" or, any other
day, "Saturday 26 Dec 8:30 PM", and each value is at most 30 characters:

| template | variable | what it is |
| --- | --- | --- |
| `booking_due` | `deadline` | by when a held date time has to be confirmed or paid for |
| `date_answer` | `deadline` | by when to say whether they were at a date they're said to have missed |
| `date_set` | `time`, `place` | when the confirmed date is, and the café |
| `date_changed` | `time` | a date time that is off: a café can't host it, or the other person turned it down |
| `date_cancelled` | `time` | the date that was cancelled |
| `signup_refused_age` | `age` | the youngest age Mila takes, such as 21 |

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
never been tried against Cashfree: try it with `CASHFREE_ENV` set to `sandbox` first, once with
Aadhaar and once with a driving licence (the licence answer's field names are a guess; a licence it
can't read goes to a call). Members who can't use DigiLocker choose a call, so someone still has to
make calls. Set these with `sudo mila config set <KEY>`; to go back to calls, set it to `manual`.

**Banned faces and later selfies.** A ban keeps one picture of the person's face, and every new
selfie is held against them; members are also asked for a new selfie from time to time, which
safety staff check on the same page. With `PHOTO_MODERATION=rekognition` the pictures also go into
the Rekognition collection `mila-banned-faces` (the key then also needs `CreateCollection`,
`IndexFaces`, `SearchFacesByImage` and `DeleteFaces`, beside the three `Detect`/`Compare` calls).
This has not been tried against AWS: after switching it on, ban a test account and check that its
face is matched. If you switch Rekognition off again, delete the collection by hand.

**Cafés.** Dates are booked at cafés and times that an owner adds on the staff site, under
`/admin/venues`. Until a city has a café with free times, a mutual yes there has nothing to book.
Give each café a contact email, or link it to its partner account: it is how the café hears that a
date is booked or cancelled, and linked partners also see their times in the portal and can say they
can't host one. A booking at a café with neither raises an alert, so someone can ring them.

**Sign-in texts.** Every code is a paid text, so there are limits. The first three are settings
under `/admin/config`:

| Limit | Default | Why that figure |
| --- | --- | --- |
| `sms_daily_cap`: texts in a day | 500 | It is what bounds the bill: new numbers get at most their part of it, and no more than twice as many texts go out in all. Members stay signed in, so most texts are sign-ups |
| `sms_member_share_percent`: of those, kept for numbers that already have an account | 30 | Once 350 texts have gone out in a day, only numbers with an account are texted, so a rush of new ones can't stop members signing in |
| `sms_ip_hourly_cap`: codes asked from one network address (an IPv6 /64) in an hour | 100 | An event of 60 or 70 people on one Wi-Fi, some asking twice |
| Codes to one number | 5 an hour from one address, 15 in all | Nobody can use up a person's codes from one place, and no number is bombed |
| Codes asked for, and typed, from one address (`deploy/compose.yml`) | 150 in five minutes, 30 at once | Stays above the hourly figure |

Nobody who asks for a code is told whose number it is. A blocked number, and a new number once
new numbers' part is used, are told a code was sent and get none; the code screens then say to try
later or write to you. Every request counts against its number and its address, texted or not; only
requests with a text to go count towards the day.

You are warned (`sms_cap_near`, `sms_ip_near`) at half of the new numbers' part and half of one
address's hour. `sms_newcomers_full` means new numbers are getting no text, `sms_cap_reached` that
the day's texts have reached the limit, or that nobody can ask any more. Before a launch or a large
event, raise `sms_daily_cap` to cover everyone you expect, and put the MSG91 balance to match.

**Live updates.** The server takes 5,000 live connections at once, with 500 new subscriptions and
2,500 messages a second (`deploy/compose.yml`). Each signed-in app joins one channel of its own,
and the database sends each update to the people it is for. In an earlier test, 5,000 idle connections
with three subscriptions each took Realtime about 1 GB, the proxy 0.6 GB and the gateway 0.45 GB; each of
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
`refund.failed`. Every receipt keeps the business's name and address as they were when the money
was taken: they are the `LEGAL_ENTITY_NAME` and `LEGAL_ENTITY_ADDRESS` you gave setup (`mila config
set` changes them), so check them under **Money** on `/admin/config`, with your GSTIN if you have
one. Then switch **Payments enabled** on there; the review says what is still missing. Use the
screen, not the database. The apps show it within five minutes. This has only been tried against a
stand-in.

**A second opinion on chat messages (off).** The scam rules in the database always run. A model can
also be asked to queue suspicious messages for a person; the words are sent without names or ids.
With the key, a model id and the switch all set, the privacy notice names the processor by itself
and members are asked to agree to it again. Set the key and the model id, then switch it on:

```sh
sudo mila config set ANTHROPIC_API_KEY
sudo mila config set CHAT_SCREEN_MODEL
db "update public.app_config set value = 'true' where key = 'chat_ai_screening'"
```

**Sign in.** With SMTP set, open `https://mila.example.in/login` and enter the owner's email
address. Without it the page still says a link is on its way, and none is ever sent. Add colleagues on the staff site under `/admin/staff` (the invitation is sent through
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

**What the privacy notice names.** The notice members agree to in the app, and the privacy page,
take where the data is kept and who checks identities and photos from `LEGAL_HOSTING`,
`LEGAL_IDENTITY_PROVIDER` and `LEGAL_PHOTO_PROVIDER`, and name each company this install is set up
to use: the text message service, Cloudflare (tunnel mode), Firebase, Resend, Sentry, OpenAI,
Anthropic, Rekognition and an off-site bucket. So keep those answers true. When the notice comes
to say more than members agreed to (something new is set up, the data moves, or it is kept longer),
every member is asked to agree to it again, and each is told once by push, or without push by the
`action_needed` text (so a change can send as many texts as you have members without push). Until
they agree the app shows them no introductions, chats, dates or events, and nothing of theirs goes
to OpenAI or Anthropic; they can still download their data or delete their account, and their safety screens
(the date, the check-in, help, sharing, reporting and blocking) stay open. Setting the value back
does not undo it. `mila config set`
says so before it saves and asks you to confirm (from a script, add `--yes`), and the settings page
says so before you save. After an edit of `/etc/mila/.env` by hand, `mila up` only says it once
done. Change such a setting at a quiet hour. To ask everyone again for another reason, raise
`consent_notice_version` on `/admin/config`.

**Alerts.** Problems are recorded in the database and sent to the webhook, the on-call phones and
the on-call inbox within a minute. A serious one (`p0`) repeats every five minutes until staff
acknowledge it, twelve times at most. If the database or the functions are down, the health check
writes to the webhook itself, so set a webhook even if you use phones. Among what is watched: a
filling disk, a missing backup, a PC that has stopped reporting, scheduled jobs that fail or stop,
and messages or sign-in codes that don't go out.

**Watch it from outside.** Point an uptime monitor at each of these, every minute or five, and have
it call or message the person on call. The server cannot tell you that it is unreachable.

| Address | Expect | What it shows |
| --- | --- | --- |
| `https://api.mila.example.in/functions/v1/healthz` | 200 | The API and the database answer |
| `https://mila.example.in/healthz` | 200 | The website answers and reads the database |
| `https://mila.example.in/healthz/engine` | 200 | The matching engine is running |
| `https://mila.example.in/s/uptime-check-000000000000` | 404 | The page a friend opens for a shared date works (a made-up link; if it can't ask the database it answers 200) |
| `https://api.mila.example.in/functions/v1/razorpay-webhook` | 200 | Razorpay's messages can be received and checked. Add it once `RAZORPAY_WEBHOOK_SECRET` is set; it answers 503 without it |

Then `sudo mila doctor --alert` and check that the test alert arrives.

**Service levels.** The targets are 95 requests in 100 answered within 400 ms and the service up
99.5 % of the month (about 3 h 40 min down). The server measures both from its own logs and shows
them on the staff site under **Service levels**. It alerts when, over the last hour, more than 5 in
100 requests were slower, more than 5 in 1,000 failed, or the database logged a request over 500 ms.
The statements are in `sudo mila logs db` (search for `duration:`); the values in them are not
logged.

**Travel times.** Who can meet depends on the minutes between the areas members live in. A new
install guesses them from the straight line. Before the first matching, give it a map key and
import real ones:

```sh
sudo mila config set GOOGLE_ROUTES_API_KEY   # or OLA_MAPS_API_KEY
sudo mila travel-times
```

It asks for every pair of areas of each city (about 4,500 pairs for the two cities: check the
provider's price for that many), as typical drives on a Saturday at noon, and again once a month.
A failed monthly import alerts and is retried the next day. The figures are estimates, not live
traffic; a time you type under `/admin/config` is kept, and no import changes it. Neither
provider is sent anything about a member: only the middle of each area. Neither integration has
been tried against the real service, so compare a few pairs with a map after the first run.

**Error reports.** With `SENTRY_DSN` set, an error nobody expected on the website, in the server
functions or in the matching engine is sent to Sentry: its kind, its message with numbers,
addresses, keys and quoted words taken out, and where in the code it happened; never a request or
who it was. Both DSNs add Sentry to the privacy notice (see "What the privacy notice names").

**Open a city.** A new install has every city closed: people can sign up and wait, and nobody gets
in. Under `/admin/config`, press **Change Bengaluru**, tick **Open to members**, and press **Save
Bengaluru**. **Weekly introductions** waits for the pool (section 12); ticking it shows how many
women and men are ready before it is saved. Use the screen, not the database: it keeps the two in
step, and `mila doctor` fails if introductions are on for a closed city.

**Introductions.** Each week's pairs are reviewed under `/admin/matches`. Without
`ANTHROPIC_API_KEY` each note is a plain line about what the two share ("You both ..."), the same
for both, and can be approved as it is or rewritten. A run that proposes no pair says why.

**The apps.** Phone apps are built elsewhere (see `apps/mobile`) and need the API address,
`https://api.mila.example.in`, and `SUPABASE_PUBLISHABLE_KEY` from `/etc/mila/.env`. Both are
public values. No other value from that file ever goes into an app.

## 6. Trying it with test members

Test members use `+9100` numbers, which no person holds.

```sh
sudo mila seed-test --city blr --count 8   # complete members; prints codes for up to three
sudo mila test-login add +910000000099 7   # one more fixed code (five at most), here for 7 days
sudo mila test-login off                   # remove every fixed code
sudo mila purge-test                       # delete the test members and everything of theirs
```

Test members only ever meet test members. Once the city is open (section 5), press **Test run** on
`/admin/matches` to match them with each other, then review and send the run there. A run finds
nobody while **Weekly introductions** is off, so tick it for the test and untick it afterwards
(until the city passes the gate in section 12). Don't leave it on over a Wednesday night, when real
members would be matched too.

`seed-test` refuses on a real install if a release can't keep the two apart. The fixed codes are the only way to sign in before SMS works, and can be given to an app
store's reviewer ([publishing.md](publishing.md), step 5).

## 7. Backups and restore

Every hour: a consistent copy of the database (with the key that opens its stored secrets), the
stored files and the settings, encrypted, to `/srv/mila/backups` and to `BACKUP_OFFSITE`. Once a
day a plain database dump goes in too. Kept: 48 hourly, 14 daily, 4 weekly, so a deleted account
leaves the backups within about a month; say so in the privacy notice. Each week the newest
backup is restored into a throwaway database to prove that it works.

Set the off-site copy early: a folder on another disk or on a share mounted from another machine,
or a bucket. A folder has to exist already and be on another disk; make the disk or share mount at
every start (`/etc/fstab`). If it later goes missing, the backup fails and you are alerted: nothing
is written to the PC in its place. After replacing the disk, give the setting again.

```sh
sudo mila config set BACKUP_OFFSITE          # /mnt/backup/mila or s3:https://<endpoint>/<bucket>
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

If there is nothing new, or the release can't be fetched, it says so and changes nothing.
Otherwise it backs up, builds, applies new database migrations, restarts one service at a time and
runs `doctor`. It then removes the images of releases older than the one
before. If that fails it goes back to the previous release. Database
migrations are not undone: if the old release then misbehaves, restore the backup taken just
before (`mila restore --list`). Don't edit files in `/opt/mila`; `update` refuses if you have.

The versions of everything Mila runs are pinned in `deploy/versions.lock` and change only with a
release.

## 9. Day to day

| Command | Does |
| --- | --- |
| `sudo mila status` | what is running, waiting migrations |
| `sudo mila logs <service> -f` | follow a service: `functions`, `auth`, `web`, `engine`, `db`, `caddy`, `cloudflared` |
| `sudo mila down`, `sudo mila up` | stop and start everything (`status` and `doctor` say when it is stopped) |
| `sudo mila studio on` | database browser on the PC only; from your computer `ssh -L 3001:localhost:3001 <pc>`, then `http://localhost:3001`. It has full access: `mila studio off` when done |
| `sudo mila doctor` | check the whole install |

A service that becomes unhealthy is restarted automatically, three times an hour at most; then
you get an alert.

### Logs, kept for a year

The privacy policy says security and activity logs are kept at least a year. Mila keeps them for
400 days:

- the proxy's access log, without query strings or headers, in `/srv/mila/caddy/data/log/`. Old
  files are compressed and only their age removes them;
- what each service writes, copied every minute (and before an update or a changed setting
  replaces its container) into a file per service and day in `/srv/mila/logs/`, compressed once
  the day is over;
- staff actions, in the database's audit log, which is never trimmed.

Both folders go into the backups once a day, in snapshots of their own, and a restore onto a new PC
brings them back. Read an old day with `sudo zcat /srv/mila/logs/functions-2027-01-05.log.gz`.
`mila logs <service>` shows only what is recent.

**What it takes.** A request is about 30 bytes of compressed access log. A thousand members making
200 requests a day each come to about 6 MB a day, or 2.5 GB a year; ten thousand to about 25 GB.
The services write much less. Keep twice that free on the PC and on the backup's disk or bucket.
`sudo mila doctor` says what the logs take, and the disk alert at 85% full covers them. Don't
delete logs younger than a year to make room: add a disk.

The timers make the copies. A test install has none, so run `sudo mila logs archive` there.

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
| Staff get no sign-in mail, or a "sign-in email could not be sent" alert | `sudo mila doctor` sends you a sign-in link and says why it did not go; the `SMTP_*` settings, `mila logs auth`. Meanwhile `sudo mila staff link <email>` |
| Everyone stays on the waiting list | the city is not open: `sudo mila doctor`, then section 5 "Open a city" |
| A backup says a folder is not there | plug in or mount its disk or share, then `sudo mila backup` |
| Someone lost their authenticator app | after checking it is really them: `db "delete from auth.mfa_factors where user_id = (select id from auth.users where email = '<email>')"` (`db` as in section 5); they add it again at `/admin/mfa` |
| "Too many wrong codes" | five wrong codes lock a number or address for 15 minutes; it clears by itself |
| No sign-in codes for anyone, and an `sms_cap_reached` alert | code requests reached twice `sms_daily_cap` (1,000 by default). Look in `mila logs functions` for abuse first, then raise `sms_daily_cap` on `/admin/config` |
| New numbers get no code but members do, and an `sms_newcomers_full` alert | new numbers have used their part of the day. Check for abuse, then raise `sms_daily_cap` |
| One person gets no code and the screen says it was sent | their number may be blocked (`/admin/safety/bans`), or new numbers' part of the day is used; otherwise `mila logs functions`, search for `sms_failed` |
| Codes refused at an event, after an `sms_ip_near` alert | one Wi-Fi reached its hour's limit: raise `sms_ip_hourly_cap` for the day, or ask people to use mobile data |
| A `match_run_failed` or `match_run_missing` alert | `mila logs engine`; if the engine ran out of memory, raise `ENGINE_MEM_LIMIT` (section 5). Then start the week's run on `/admin/matches` |
| A "the app is slow" or "database is slow" alert | **Service levels** on the staff site; `mila logs db`, search for `duration:`; `docker stats` for a service short of memory or processor |
| A "requests are failing" alert | `mila logs functions`, `mila logs rest`, `mila logs web`; `sudo mila doctor` |
| A "matching found no pairs" alert | `/admin/matches`: the run says why. A small pool is the usual reason |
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
- Someone with many network addresses can still use up the thirty codes an hour one phone number
  may ask for, and keep its owner from signing in while they keep it up. Asking every half minute
  does the same, briefly each time.
- Only requests with a text to send count towards the day's texts. So just as new numbers' part of
  the day fills, someone can learn from their own new number whether an earlier request was texted,
  and so whether that number had an account. It takes hundreds of paid texts for one number and
  rings the `sms_newcomers_full` alert.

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
- [ ] The breach text (`breach_notice`) is registered and its id set, and you have read
      [breach.md](breach.md), [incident.md](incident.md), [drop-night.md](drop-night.md) and
      [data-request.md](data-request.md)

### Launch gates

These are decisions, not tests. Don't pass one by default.

- [ ] **Before weekly introductions:** about 150 verified women and 150 verified men, approved, in
      the city. With fewer, matches are weak and weeks come up empty. Until then, run events and
      introduce people by hand under `/admin/matches`. The settings page shows the numbers when
      you switch **Weekly introductions** on.
- [ ] **Before selling the date pass:** ask both stores. Send each a build with the pass switched
      on for review, say what it is (a table at a café with a fixed first-date order) and ask
      whether it may be paid outside the store. Selling it through the stores' own billing is not
      built: if either refuses, leave **Payments enabled** off.
- [ ] **Before opening to the public:** an external penetration test, short, of the live install.
      Ask them to try to read another member's data or photos (row rules, signed links, guessed
      ids), to take over an account or a staff login, and to abuse the sign-in texts. Fix what they
      find.
- [ ] **Before anyone posts about Mila for you:** the advertising checklist below.

### Creator and partner posts (ASCI)

The Advertising Standards Council of India requires anything given for a post to be disclosed. For
every creator, host or ambassador who gets payment, a free pass, free entry, goods or barter:

- [ ] The post carries a clear **"Ad"** label (or the platform's paid-partnership label), seen
      without opening "more": at the start of a caption, on the picture of a story, and said and
      shown in a video for long enough to read.
- [ ] The label is in the language of the post, and not buried among hashtags.
- [ ] Claims about Mila are true: no invented member numbers, success stories or safety promises.
- [ ] No member appears without their written permission.
- [ ] The creator has this list in writing, and someone checks each post when it goes up.
