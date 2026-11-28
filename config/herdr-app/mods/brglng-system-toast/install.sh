#!/bin/bash
set -eu

if [[ $(uname -s) != Darwin ]]; then
    echo "Herdr Notifications requires macOS." >&2
    exit 1
fi

src=$(cd "$(dirname "$0")" && pwd)
applications="$HOME/Applications"
app="$applications/Herdr Notifications.app"
bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$src/Info.plist")
mkdir -p "$applications"
if [[ -e "$app" || -L "$app" ]]; then
    if [[ -L "$app" ]] || [[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist" 2>/dev/null) != "$bundle_id" ]]; then
        echo "Refusing to replace an unrelated bundle at $app" >&2
        exit 1
    fi
fi

stage=$(mktemp -d "$applications/.herdr-notifications.XXXXXX")
trap 'rm -rf "$stage"' EXIT
bundle="$stage/Herdr Notifications.app"
mkdir -p "$bundle/Contents/MacOS"
cp "$src/Info.plist" "$bundle/Contents/Info.plist"
/usr/bin/xcrun swiftc -O "$src/Notifications.swift" -o "$bundle/Contents/MacOS/HerdrNotifications"
/usr/bin/codesign --force --sign - "$bundle"
/usr/bin/codesign --verify --strict "$bundle"

if [[ -d "$app" ]]; then
    mv "$app" "$stage/previous.app"
fi
if ! mv "$bundle" "$app"; then
    if [[ -d "$stage/previous.app" ]] && ! mv "$stage/previous.app" "$app"; then
        trap - EXIT
        echo "Previous helper retained at $stage/previous.app" >&2
    fi
    exit 1
fi
printf 'Installed %s\n' "$app"
