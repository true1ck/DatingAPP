#!/usr/bin/env bash
# Prints the version name of a release: from a tag app-vX.Y.Z, else from
# pubspec.yaml.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ "${GITHUB_REF_TYPE:-}" = tag ]; then
  version=${GITHUB_REF_NAME#app-v}
else
  version=$(sed -n 's/^version:[[:space:]]*\([0-9.]*\).*/\1/p' pubspec.yaml)
fi
# Both stores want three numbers.
grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' <<< "$version" || {
  echo "::error::'$version' is not a version such as 1.2.3 (tags are app-v1.2.3)." >&2
  exit 1
}
printf '%s\n' "$version"
