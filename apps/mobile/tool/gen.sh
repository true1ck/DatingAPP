#!/bin/sh
# Generates what is not committed. Run it after cloning and after editing
# lib/l10n/parts. Arguments go to `flutter pub get`, which builds the strings.
set -eu
cd "$(dirname "$0")/.."
# Before pub get: it fails if the merged file is missing.
dart tool/merge_arb.dart
flutter pub get "$@"
