#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${LOOKUP_CARDS_DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/lookupcards-tests.XXXXXXXX")"
trap 'rm -rf -- "$scratch"' EXIT
mkdir -p "$root/work/Modules"
xcrun swiftc -parse-as-library -swift-version 6 -D LOOKUP_CARDS_TESTS \
    -target "$(uname -m)-apple-macosx14.0" -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    -module-cache-path "$root/work/Modules" "$root"/Sources/*.swift "$root"/Tests/*.swift \
    -o "$scratch/regression"
"$scratch/regression" "$scratch"
