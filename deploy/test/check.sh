#!/usr/bin/env bash
# Static checks of deploy/: no install and no secrets needed, only Docker.
set -euo pipefail

MILA_DEPLOY=$(cd "$(dirname "$0")/.." && pwd)
MILA_REPO=$(dirname "$MILA_DEPLOY")
export MILA_DEPLOY MILA_REPO
# Never pulled by an install; only for these checks.
SHELLCHECK_IMAGE=koalaman/shellcheck:v0.11.0

# shellcheck source=lib/common.sh
. "$MILA_DEPLOY/lib/common.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0
problem() {
  printf 'FAIL  %s\n' "$*"
  failed=1
}
passed() { printf 'ok    %s\n' "$*"; }

if (cd "$MILA_DEPLOY/supabase" && grep -E '^[0-9a-f]{64}  ' UPSTREAM | sha256sum -c --quiet); then
  passed "the vendored Supabase files are unmodified"
else
  problem "deploy/supabase differs from its checksums in UPSTREAM"
fi

# Every edge function is either published by the proxy or internal. auth-otp,
# auth-verify and storage-sign are reached only through a rewrite of an Auth or
# Storage address, so they count as internal.
internal=' admin-unblock-phone auth-otp auth-send-sms auth-verify banned-faces chat-screen email-send embed-answers export-build hard-delete member-access ops-alert payments-reconcile purge-files push-send refunds-send storage-sign travel-times '
# Published by name.
listed=$(grep '@functions path ' "$MILA_DEPLOY/caddy/Caddyfile" |
  grep -oE '/functions/v1/[a-z0-9-]+' | sed 's|.*/||' | sort -u)
unsorted=
for dir in "$MILA_REPO"/supabase/functions/*/ "$MILA_DEPLOY"/functions/*/; do
  name=$(basename "$dir")
  [[ $name == _* || $name == tests ]] && continue
  if grep -qx "$name" <<<"$listed"; then
    [[ $internal != *" $name "* ]] || unsorted+=" $name(internal,but-published)"
  else
    [[ $internal == *" $name "* ]] || unsorted+=" $name"
  fi
done
if [ -z "$unsorted" ]; then
  passed "every edge function is published or internal on purpose"
else
  problem "add to the Caddyfile allowlist, or to the internal list in deploy/test/check.sh:$unsorted"
fi

# Every setting the functions read is either wired into the stack and offered in
# env.example, or belongs to a stand-in that only a test install may have.
example="$MILA_REPO/supabase/functions/.env.example"
wired=$(sed -n '/^  functions:/,/^  engine:/s/^      \([A-Z0-9_]*\):.*/\1/p' "$MILA_DEPLOY/compose.yml")
missing=
while read -r name; do
  case $name in
    ALLOW_STAND_INS | STAND_IN_* | *_BASE_URL | SANDBOX_WEBHOOK_SECRET)
      ! grep -qx "$name" <<<"$wired" || missing+=" $name(stand-in,but-in-production)"
      ;;
    *) grep -qx "$name" <<<"$wired" || missing+=" $name" ;;
  esac
done < <(sed -n 's/^\([A-Z][A-Z0-9_]*\)=.*/\1/p' "$example")
# What a function reads from the settings file must be there to fill in.
while read -r name; do
  grep -q "^$name=" "$MILA_DEPLOY/env.example" || missing+=" $name(not-in-env.example)"
done < <(sed -n '/^  functions:/,/^  engine:/p' "$MILA_DEPLOY/compose.yml" |
  grep -oE "\\$\\{[A-Z][A-Z0-9_]*" | cut -c3- | sort -u |
  grep -vE '^(JWT_JWKS|MILA_REPO|MILA_VERSION|EDGE_RUNTIME_IMAGE)$')
if [ -z "$missing" ]; then
  passed "every function setting is wired into the stack"
else
  problem "deploy/compose.yml or env.example is missing:$missing"
fi

flutter=$(locked FLUTTER_VERSION)
# shellcheck disable=SC2016  # the text as it is written in those files
if [[ $(locked FLUTTER_COMMIT) =~ ^[0-9a-f]{40}$ ]] &&
  grep -q 'rev-parse HEAD)" = "${FLUTTER_COMMIT}"' "$MILA_DEPLOY/caddy.Dockerfile" &&
  grep -q 'FLUTTER_COMMIT: ${FLUTTER_COMMIT}' "$MILA_DEPLOY/compose.yml"; then
  passed "the web client's Flutter is checked against a commit"
else
  problem "versions.lock, compose.yml and caddy.Dockerfile must pin FLUTTER_COMMIT"
fi
if ! grep -q 'flutter-version:' "$MILA_REPO/.github/workflows/mobile.yml" 2>/dev/null ||
  grep -q "flutter-version: \"$flutter\"" "$MILA_REPO/.github/workflows/mobile.yml"; then
  passed "the web client is built with the app's Flutter version"
else
  problem "FLUTTER_VERSION in versions.lock differs from .github/workflows/mobile.yml"
fi

# The jobs that hold signing keys run only code named by a full commit, restore no
# cache and keep no token; the only job that may write holds no key.
release="$MILA_REPO/.github/workflows/mobile-release.yml"
unsafe=
! grep -E '^ *(- )?uses:' "$release" | grep -qvE '@[0-9a-f]{40}( |$)' || unsafe+=" an-action-not-named-by-commit"
[ "$(grep -c 'uses: actions/checkout@' "$release")" = "$(grep -c 'persist-credentials: false' "$release")" ] ||
  unsafe+=" a-checkout-keeps-its-token"
! { grep -E 'actions/cache|^ *(pub-)?cache:' "$release" | grep -qv 'cache: false$'; } || unsafe+=" a-cache"
! grep -q 'write-all' "$release" || unsafe+=" write-all"
grep -q '^  contents: read$' "$release" || unsafe+=" no-read-only-default"
unsafe+=$(awk '
  function judge() { if (writes && keys) printf " %s-has-keys-and-can-write", job }
  /^jobs:/ { jobs = 1; next }
  jobs && /^  [A-Za-z0-9_-]+:$/ { judge(); job = $1; sub(/:$/, "", job); writes = keys = 0 }
  jobs && /: write( |$)/ { writes = 1 }
  jobs && (/secrets\./ || /^    environment:/) { keys = 1 }
  END { judge() }' "$release")
if [ -z "$unsafe" ]; then
  passed "the release workflow keeps its signing keys apart"
else
  problem ".github/workflows/mobile-release.yml:$unsafe"
fi

if docker run --rm -v "$MILA_DEPLOY:/mnt:ro" -w /mnt "$SHELLCHECK_IMAGE" -x \
  mila lib/common.sh lib/settings.sh lib/setup.sh lib/database.sh lib/stack.sh lib/backup.sh lib/health.sh \
  lib/admin.sh lib/logs.sh lib/service.sh lib/travel.sh test/check.sh test/settings.sh test/door.sh test/e2e.sh test/run.sh test/shim/npx test/shim/docker; then
  passed "shellcheck"
else
  problem "shellcheck"
fi

# What `mila` does with what is typed, and with what goes wrong.
"$MILA_DEPLOY/test/settings.sh" || failed=1

# Not root for the functions, and one capability for the proxy (which door.sh
# starts that way).
if grep -q '^USER 65534' "$MILA_DEPLOY/functions.Dockerfile" &&
  sed -n '/^  caddy:/,/^networks:/p' "$MILA_DEPLOY/compose.yml" | grep -qF 'cap_drop: [ALL]'; then
  passed "the functions and the proxy run with less than root's powers"
else
  problem "functions.Dockerfile needs a USER, and compose.yml cap_drop for caddy"
fi

if grep -q 'pip install --require-hashes' "$MILA_REPO/services/engine/Dockerfile" &&
  ! grep -qE '^pip install|--no-deps \.' "$MILA_REPO/services/engine/Dockerfile" &&
  grep -q -- '--hash=sha256:' "$MILA_REPO/services/engine/requirements.lock"; then
  passed "the engine's packages are installed by hash"
else
  problem "services/engine must install from a lock with hashes, and nothing outside it"
fi

# run.sh sees that the dump is gone after a backup that worked; this is the
# same for one that didn't finish.
# shellcheck disable=SC2016  # the text as it is written in that file
if grep -qF 'rm -rf /backup/base /backup/mila.dump' "$MILA_DEPLOY/lib/backup.sh" &&
  grep -qF '"$MILA_DATA/state/pgbackup/mila.dump"' "$MILA_DEPLOY/lib/backup.sh"; then
  passed "no backup leaves the plain database dump on disk"
else
  problem "backup.sh must remove /backup/mila.dump before it starts and after uploading"
fi

# The web app's settings, likewise: build arguments and runtime environment.
web_example="$MILA_REPO/apps/web/.env.example"
web_wired=$(sed -n '/^  web:/,/^  caddy:/s/^ *\([A-Z][A-Z0-9_]*\):.*/\1/p' "$MILA_DEPLOY/compose.yml")
missing=
while read -r name; do
  grep -qx "$name" <<<"$web_wired" || missing+=" $name"
done < <(sed -n 's/^#\{0,1\} *\([A-Z][A-Z0-9_]*\)=.*/\1/p' "$web_example")
# A build argument the Dockerfile doesn't declare is silently dropped.
while read -r name; do
  grep -q "^ARG $name\b" "$MILA_DEPLOY/web.Dockerfile" || missing+=" $name(no-ARG)"
done < <(sed -n '/^  web:/,/^    mem_limit:/s/^        \([A-Z][A-Z0-9_]*\):.*/\1/p' "$MILA_DEPLOY/compose.yml")
if [ -z "$missing" ]; then
  passed "every web setting is wired into the stack"
else
  problem "deploy/compose.yml or web.Dockerfile is missing:$missing"
fi

# A live install must not take a test's stand-in settings.
accepts() { (CFG=([MILA_MODE]="$1" ["$2"]="$3") && refuse_stand_ins) >/dev/null 2>&1; }
if ! accepts tunnel STAND_IN_PAYMENTS yes && ! accepts public RAZORPAY_BASE_URL http://fakes:8200/razorpay &&
  ! accepts tunnel ALLOW_STAND_INS yes && accepts tunnel RAZORPAY_KEY_ID rzp_live_x &&
  accepts internal STAND_IN_PAYMENTS yes; then
  passed "setup refuses vendor stand-ins outside a test install"
else
  problem "refuse_stand_ins lets a stand-in through, or refuses what it shouldn't"
fi

# The proxy with its rate-limit module, to validate the Caddyfile with.
caddy_server=mila-check/caddy:server
docker build -q -f "$MILA_DEPLOY/caddy.Dockerfile" --target server -t "$caddy_server" \
  --build-arg CADDY_IMAGE="$(locked CADDY_IMAGE)" \
  --build-arg CADDY_BUILDER_IMAGE="$(locked CADDY_BUILDER_IMAGE)" \
  --build-arg CADDY_RATELIMIT_VERSION="$(locked CADDY_RATELIMIT_VERSION)" \
  "$MILA_REPO" >/dev/null

# Versions that carry fixes: the backup tool, and the libraries caddy.Dockerfile
# replaces, none of which may be older than the one Caddy itself asks for.
older_than() { [ "$(printf '%s\n' "$1" "$2" | sort -V | head -n 1)" != "$2" ]; }
restic=$(locked RESTIC_IMAGE)
restic=${restic#*:}
old=
! older_than "${restic%@*}" 0.20.0 || old+=" restic-${restic%@*}"
built=$(docker run --rm --network none "$caddy_server" caddy build-info |
  awk '$1 == "dep" { was[$2] = $3 } $1 == "=>" { print $2, was[$2], $3 }')
for entry in golang.org/x/net=v0.64.0 github.com/klauspost/compress=v1.20.2; do
  read -r _ asked got <<<"$(grep "^${entry%=*} " <<<"$built" || true)"
  if [ -z "$got" ] || older_than "$got" "${entry#*=}" || older_than "$got" "$asked"; then
    old+=" ${entry%=*}(${got:-not replaced}; Caddy asks for ${asked:-?})"
  fi
done
if [ -z "$old" ]; then
  passed "the backup tool and the proxy's libraries have their fixes"
else
  problem "older than the version with the fix (versions.lock, caddy.Dockerfile):$old"
fi

"$MILA_DEPLOY/test/door.sh" "$caddy_server" || failed=1

# The Compose files and the Caddyfile, as each mode would use them.
for mode in public tunnel internal; do
  MILA_ENV_FILE="$work/$mode.env"
  export MILA_ENV_FILE
  sed -e "s|^MILA_MODE=.*|MILA_MODE='$mode'|" \
    -e "s|^MILA_DATA=.*|MILA_DATA='$work/data'|" \
    -e "s|^MILA_DOMAIN=.*|MILA_DOMAIN='app.mila.test'|" \
    -e "s|^MILA_API_DOMAIN=.*|MILA_API_DOMAIN='api.mila.test'|" \
    "$MILA_DEPLOY/env.example" >"$MILA_ENV_FILE"
  # shellcheck disable=SC2034  # load_config fills it again
  CFG=()
  load_config
  if compose config --quiet 2>"$work/err"; then
    passed "compose files, $mode mode"
  else
    problem "compose files, $mode mode: $(cat "$work/err")"
  fi

  case $mode in
    public) site=(-e API_SITE=api.mila.test -e WEB_SITE=app.mila.test -e TLS_DIRECTIVE= -e "ACME_EMAIL_DIRECTIVE=email a@mila.test") ;;
    tunnel) site=(-e API_SITE=http://api.mila.test:8080 -e WEB_SITE=http://app.mila.test:8080 -e TLS_DIRECTIVE= -e ACME_EMAIL_DIRECTIVE=) ;;
    internal) site=(-e API_SITE=api.mila.test:8443 -e WEB_SITE=app.mila.test:8443 -e "TLS_DIRECTIVE=tls internal" -e ACME_EMAIL_DIRECTIVE=) ;;
  esac
  if docker run --rm --network none -v "$MILA_DEPLOY/caddy/Caddyfile:/etc/caddy/Caddyfile:ro" \
    "${site[@]}" -e MILA_HTTP_PORT=8080 -e MILA_HTTPS_PORT=8443 -e API_ORIGIN=https://api.mila.test \
    -e API_WS_ORIGIN=wss://api.mila.test -e TRUSTED_PROXIES=127.0.0.1/32 \
    "$caddy_server" caddy validate --adapter caddyfile --config /etc/caddy/Caddyfile >"$work/err" 2>&1; then
    passed "Caddyfile, $mode mode"
  else
    problem "Caddyfile, $mode mode: $(tail -n 3 "$work/err")"
  fi
done

exit $failed
