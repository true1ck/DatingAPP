# Try the apps with sample data

One command starts everything: the database and server, the member app, the website, and twelve
sample members with introductions at every stage, a chat, three cafés, three events and a few items
for your team. Nothing is real: no text messages, payments or identity checks. Each start begins
with fresh data. To put your own portraits on the profiles, start with
`TRY_PHOTOS=<folder> bash scripts/try.sh`, the folder holding `woman-01.jpg`, `man-01.jpg` and so on.

## In the cloud (GitHub Codespaces)

1. Open <https://codespaces.new/true1ck/DatingAPP/tree/dev> and press **Create codespace**.
2. Wait. The first start takes several minutes; the terminal at the bottom says **Ready**.
3. Open the **Ports** tab, open port 8080 in the browser and add `/try` to the address.

The link works for you alone, signed in to GitHub (on a phone too). The Codespace sleeps after 30
minutes without use; open it again from <https://github.com/codespaces>, and stop it there when
you have finished. It uses your account's free monthly hours.

## On your Mac

Needs [Docker Desktop](https://www.docker.com/products/docker-desktop/) (running) and Node 22
(`brew install node@22`).

```sh
git clone -b dev https://github.com/true1ck/DatingAPP.git
cd DatingAPP
bash scripts/try.sh
```

Then open <http://localhost:8080/try>. Ctrl-C stops it.

**In the iPhone Simulator** (needs Xcode, opened once, and `brew install --cask flutter`): leave the
first command running and, in a second window, run `bash scripts/try.sh ios`.

## Signing in

The `/try` page lists the sample members' numbers; the code is always `123456`. It also has buttons
that sign you in to the staff pages and to a café partner's pages.

## What differs from a real install

It is the development server behind one local address, not the production install
([production.md](production.md)). Push notifications and email are not sent.
