#!/usr/bin/env bash
# Builds the Android release packages into build/release/: a universal APK, one
# APK per processor type, the app bundle for Play, and their SHA-256 sums. Then
# checks who signed them and what they ask for.
#
#   tool/release_android.sh prod|staging <version> <build number>
#
# Needs config/<env>.json and the upload key, either as MILA_KEYSTORE_PATH or
# as ANDROID_KEYSTORE_BASE64, with MILA_KEYSTORE_PASSWORD, MILA_KEY_ALIAS and
# MILA_KEY_PASSWORD. Without a key, staging is signed with the debug key and
# prod fails.
set -euo pipefail
cd "$(dirname "$0")/.."

flavor=${1:?prod or staging}
version=${2:?version such as 1.2.3}
number=${3:?build number}

fail() {
  echo "::error::$*" >&2
  exit 1
}
[ -f "config/$flavor.json" ] || fail "config/$flavor.json is missing."

key_file=
trap '[ -z "$key_file" ] || rm -f "$key_file"' EXIT
if [ -z "${MILA_KEYSTORE_PATH:-}" ] && [ -n "${ANDROID_KEYSTORE_BASE64:-}" ]; then
  key_file=$(mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/upload.XXXXXX")
  printf '%s' "$ANDROID_KEYSTORE_BASE64" | base64 --decode > "$key_file"
  export MILA_KEYSTORE_PATH="$key_file"
fi
if [ "$flavor" = prod ] && [ -z "${MILA_KEYSTORE_PATH:-}" ]; then
  fail "A prod release needs the upload key (secrets ANDROID_KEYSTORE_BASE64, ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS, ANDROID_KEY_PASSWORD). tool/make_keystore.sh makes one."
fi

# Signing and inspection tools of the newest Android build tools.
tool() {
  command -v "$1" 2>/dev/null && return
  local sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}} found
  found=$(find "$sdk/build-tools" -mindepth 2 -maxdepth 2 -name "$1" 2>/dev/null | sort -V | tail -n 1)
  [ -n "$found" ] || fail "$1 not found: set ANDROID_HOME."
  printf '%s\n' "$found"
}

out=build/release
rm -rf "$out" build/symbols
mkdir -p "$out"
name=mila
[ "$flavor" = prod ] || name=mila-$flavor

build() {
  local what=$1 symbols=$2
  shift 2
  flutter build "$what" --release --flavor "$flavor" \
    --dart-define-from-file="config/$flavor.json" \
    --build-name="$version" --build-number="$number" \
    --obfuscate --split-debug-info="build/symbols/$symbols" "$@"
}

# One version code for every APK, so that a phone can move between them.
build apk split --split-per-abi \
  --android-project-arg=force-version-code-ignoring-abi=true
for abi in arm64-v8a armeabi-v7a x86_64; do
  cp "build/app/outputs/flutter-apk/app-$abi-$flavor-release.apk" "$out/$name-$abi.apk"
done
build apk universal
cp "build/app/outputs/flutter-apk/app-$flavor-release.apk" "$out/$name.apk"
build appbundle bundle
cp "build/app/outputs/bundle/${flavor}Release/app-$flavor-release.aab" "$out/$name.aab"
mapping=build/app/outputs/mapping/${flavor}Release/mapping.txt
[ ! -f "$mapping" ] || cp "$mapping" build/symbols/r8-mapping.txt

apksigner=$(tool apksigner)
aapt2=$(tool aapt2)
# Location, contacts, storage, exact alarms, advertising id and SMS are never
# asked for. A dependency that adds one stops the release here.
forbidden="ACCESS_(FINE|COARSE|BACKGROUND)_LOCATION|(READ|WRITE)_CONTACTS|(READ|WRITE|MANAGE)_EXTERNAL_STORAGE|READ_MEDIA_[A-Z_]+|SCHEDULE_EXACT_ALARM|USE_EXACT_ALARM|(READ|RECEIVE|SEND)_SMS|AD_ID|ACCESS_ADSERVICES_[A-Z_]+"
certificate=
for apk in "$out"/*.apk; do
  signer=$("$apksigner" verify --print-certs "$apk") || fail "$apk is not signed correctly."
  if [ "$flavor" = prod ]; then
    case "$signer" in *"CN=Android Debug"*) fail "$apk is signed with a debug key." ;; esac
  fi
  certificate=$(awk '/certificate SHA-256 digest:/ { print $NF; exit }' <<< "$signer")
  permissions=$("$aapt2" dump permissions "$apk")
  if found=$(grep -E "[.']($forbidden)'" <<< "$permissions"); then
    fail "$apk asks for a permission it must not: $found"
  fi
  case "$permissions" in
    *RECEIVE_BOOT_COMPLETED*) ;;
    *) fail "$apk lost RECEIVE_BOOT_COMPLETED: reminders would stop after a restart." ;;
  esac
done
if [ "$flavor" = prod ]; then
  bundle_signer=$(keytool -printcert -jarfile "$out/$name.aab") || fail "The app bundle is not signed."
  case "$bundle_signer" in
    *"CN=Android Debug"* | *"Not a signed jar file"*) fail "The app bundle is not signed with the upload key." ;;
  esac
fi

(cd "$out" && sha256sum -- *.apk *.aab > SHA256SUMS)

fingerprint=$(printf '%s' "$certificate" | tr 'a-f' 'A-F' | sed 's/../&:/g; s/:$//')
cat <<SUMMARY | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
### Android $flavor $version ($number)

Website settings for this release:

    ANDROID_APK_VERSION=$version
    ANDROID_APK_SIZE=$(wc -c < "$out/$name.apk" | tr -d ' ')
    ANDROID_APK_SHA256=$(sha256sum "$out/$name.apk" | cut -d ' ' -f 1)
    ANDROID_CERT_SHA256=$fingerprint

Permissions of $name.apk:

$("$aapt2" dump permissions "$out/$name.apk" | sed 's/^/    /')
SUMMARY
