#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
export DEVELOPER_DIR="${LOOKUP_CARDS_DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
root="$(mktemp -d "${TMPDIR:-/tmp}/lookupcards-webkit.XXXXXXXX")"
trap 'rm -rf -- "$root"' EXIT
mkdir -p "$root/src" "$root/web"
cp -R ../Resources/BankMarks ../Resources/NetworkMarks "$root/web/"
cp package/app/www/{bridge.html,icon.png} www/{index.html,app.js,style.css,recovery.js,sw.js,manifest.webmanifest} "$root/web/"
cp ../Sources/*.swift "$root/src/"
# Only the temporary test build uses loopback and a throwaway website data store.
sed -i '' 's/^        origin = url$/        origin = URL(string: CommandLine.arguments[1] + "\/") ?? url/' "$root/src/NASProtocol.swift"
grep -q 'origin = URL(string: CommandLine.arguments' "$root/src/NASProtocol.swift"
sed -i '' '/^        guard let url else { return false }$/a\
        if origin.scheme == "http", origin.host() == "127.0.0.1" { return url == origin }
' "$root/src/NASProtocol.swift"
grep -q 'return url == origin' "$root/src/NASProtocol.swift"
sed -i '' 's/WKWebsiteDataStore(forIdentifier: storeID)/WKWebsiteDataStore.nonPersistent()/' "$root/src/NASWebBridge.swift"
xcrun swiftc -parse-as-library -swift-version 6 -D LOOKUP_CARDS_TESTS -target "$(uname -m)-apple-macosx14.0" \
    -sdk "$(xcrun --sdk macosx --show-sdk-path)" -module-cache-path "$PWD/../work/Modules" \
    "$root/src"/*.swift tests/webkit/Client.swift -o "$root/check"
cd gateway
CARDS_WEBKIT_CLIENT="$root/check" CARDS_WEBKIT_ROOT="$root/web" go test -v -count=1 -run TestWebKitEndToEnd .
