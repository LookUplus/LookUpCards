#!/bin/bash
# Offline, dependency-free Go build. The unsigned archive intentionally contains
# no user IDs, credentials, profile, data file or developer metadata.
set -euo pipefail
root=$(cd "$(dirname "$0")" && pwd)
version=$(awk '$1 == "version" {print $3}' "$root/package/manifest")
dest=${1:-"$root/lookupcards-$version.fpk"}
if [[ "$dest" != /* ]]; then dest="$PWD/$dest"; fi
export GOTOOLCHAIN=local GOPROXY=off
[[ $(go env GOVERSION) == go1.27.5 ]] || { echo "Expected Go 1.27.5" >&2; exit 1; }
if [[ $(uname -s) == Darwin && $(uname -m) == arm64 ]]; then
    expected=7ebe7f98fd4ace4be29991a4c5c7637de265740d6f19db2177d351e5ed307e6f
    [[ $(shasum -a 256 "$(command -v fnpack)" | awk '{print $1}') == "$expected" ]] ||
        { echo 'Expected fnpack 1.3.4 darwin-arm64' >&2; exit 1; }
fi
work=$(mktemp -d "${TMPDIR:-/tmp}/lookupcards-fpk.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
stage="$work/lookupcards"
export COPYFILE_DISABLE=1
cd "$root"
cp -R package "$stage"
mkdir -p "$stage/app/www/BankMarks" "$stage/app/www/NetworkMarks"
cp ../Resources/NetworkMarks/*.svg "$stage/app/www/NetworkMarks/"
cp ../Resources/BankMarks/*.png "$stage/app/www/BankMarks/"
cp www/{index.html,style.css,app.js,recovery.js,sw.js,manifest.webmanifest} "$stage/app/www/"
chmod 755 "$stage"/cmd/*
(cd gateway &&
    go test -count=1 . &&
    CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -buildvcs=false -ldflags='-s -w' -o "$stage/app/lookupcardsd" .)
(cd "$stage" && fnpack build --nosign)
python3 verify-package.py "$stage" "$stage/lookupcards.fpk" --export "$dest"
python3 verify-package.py "$stage" "$dest"
