#!/usr/bin/env bash
# Try the apps with sample data on this machine: a Mac, Linux or a GitHub
# Codespace. Needs Docker and Node 22. See docs/runbooks/try.md.
#   bash scripts/try.sh        everything, in a browser
#   bash scripts/try.sh ios    the member app in the iPhone Simulator, while
#                              the first command is running (Mac with Xcode)
set -euo pipefail
cd "$(dirname "$0")/.."

die() {
  printf '\n%s\n' "$*" >&2
  exit 1
}
command -v node >/dev/null || die "Install Node 22 first: https://nodejs.org (or: brew install node@22)"
[ "$(node -p 'process.versions.node.split(".")[0]')" -ge 22 ] || die "Node 22 or newer is needed; this is $(node -v)"
command -v docker >/dev/null || die "Install Docker Desktop first: https://www.docker.com/products/docker-desktop/"
docker info >/dev/null 2>&1 || die "Docker is installed but not running: open Docker Desktop, then run this again"

if [ "${1:-}" = ios ]; then
  command -v flutter >/dev/null || die "Install Flutter first: brew install --cask flutter"
  xcrun simctl help >/dev/null 2>&1 || die "Install Xcode from the App Store first, and open it once"
  status=$(npx supabase status -o env 2>/dev/null) || die "Start it first, in another window: bash scripts/try.sh"
  key=$(printf '%s\n' "$status" | sed -n 's/^PUBLISHABLE_KEY="\(.*\)"$/\1/p')
  open -a Simulator
  xcrun simctl boot "$(xcrun simctl list devices available | grep -m1 'iPhone' | grep -oE '[0-9A-F-]{36}')" 2>/dev/null || true
  cd apps/mobile
  sh tool/gen.sh
  flutter gen-l10n
  exec flutter run -d iPhone --dart-define=MILA_ENV=dev \
    --dart-define=SUPABASE_URL=http://127.0.0.1:54321 --dart-define=SUPABASE_PUBLISHABLE_KEY="$key"
fi

[ -d node_modules ] || npm ci --no-audit --no-fund
exec node scripts/try/run.mjs
