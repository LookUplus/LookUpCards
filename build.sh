#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")" && pwd)"
architectures=("$(uname -m)")
if [[ "${1:-}" == "--universal" ]]; then
    architectures=(arm64 x86_64)
    shift
fi
destination="${1:-$root/outputs/LookUp Cards.app}"
developer="${LOOKUP_CARDS_DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export DEVELOPER_DIR="$developer"
modules="$root/work/Modules"
scratch="$(mktemp -d /private/tmp/lookupcards.XXXXXXXX)"
trap 'rm -rf -- "$scratch"' EXIT
bundle="$scratch/LookUp Cards.app"
mkdir -p "$modules" "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp "$root/Resources/Info.plist" "$bundle/Contents/Info.plist"
mkdir -p "$bundle/Contents/Resources/BankMarks"
cp "$root"/Resources/BankMarks/*.png "$bundle/Contents/Resources/BankMarks/"
/usr/bin/ditto --noextattr --norsrc "$root/Resources/CardFaces" "$bundle/Contents/Resources/CardFaces"
/usr/bin/ditto --noextattr --norsrc "$root/Resources/NetworkMarks" "$bundle/Contents/Resources/NetworkMarks"
if [[ -n "${LOOKUP_CARDS_BUILD_ID:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $LOOKUP_CARDS_BUILD_ID" "$bundle/Contents/Info.plist"
fi
if [[ "${LOOKUP_CARDS_BUILD_DEMO:-0}" == "1" ]]; then
    /usr/libexec/PlistBuddy -c "Add :LookUpCardsDemo bool true" "$bundle/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName LookUp Cards QA" "$bundle/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Delete :CFBundleURLTypes" "$bundle/Contents/Info.plist"
fi

xcrun swift -module-cache-path "$modules" "$root/Tools/MakeIcon.swift" "$scratch/AppIcon.icon"
xcrun actool "$scratch/AppIcon.icon" --compile "$bundle/Contents/Resources" \
    --platform macosx --target-device mac --minimum-deployment-target 14.0 --app-icon AppIcon \
    --output-partial-info-plist "$scratch/icon-info.plist" --output-format human-readable-text
icon_name=$(/usr/bin/plutil -extract CFBundleIconName raw "$scratch/icon-info.plist")
/usr/bin/plutil -insert CFBundleIconName -string "$icon_name" "$bundle/Contents/Info.plist"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
executables=()
for arch in "${architectures[@]}"; do
    executable="$scratch/LookUpCards-$arch"
    xcrun swiftc -parse-as-library -swift-version 6 -Xfrontend -disable-sandbox \
        -file-prefix-map "$root=LookUpCards" \
        -target "$arch-apple-macosx14.0" -sdk "$sdk" -module-cache-path "$modules" \
        "$root"/Sources/*.swift -o "$executable"
    executables+=("$executable")
done
if [[ ${#executables[@]} == 1 ]]; then
    mv "${executables[0]}" "$bundle/Contents/MacOS/LookUpCards"
else
    xcrun lipo -create "${executables[@]}" -output "$bundle/Contents/MacOS/LookUpCards"
fi

/usr/bin/codesign --force --sign - --timestamp=none "$bundle"
/usr/bin/ditto --noextattr --norsrc "$bundle" "$destination"
/usr/bin/xattr -dr com.apple.FinderInfo "$destination" 2>/dev/null || true
/usr/bin/codesign --verify --strict "$destination"
printf '%s\n' "$destination"
