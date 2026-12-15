#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
APP="$ROOT/dist/SkydiveMac.app"
ICONSET="$ROOT/.build/AppIcon.iconset"
ICON="$ROOT/.build/AppIcon.icns"
INSTALLED_APP="/Applications/SkydiveMac.app"
DESKTOP_LINK="$HOME/Desktop/SkydiveMac.app"

cd "$ROOT"
swift build -c release
mkdir -p "$APP/Contents/MacOS"
cp "$ROOT/.build/release/SkydiveMac" "$APP/Contents/MacOS/SkydiveMac"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
swift "$ROOT/Scripts/generate-app-icon.swift" "$ICONSET"
iconutil --convert icns --output "$ICON" "$ICONSET"
mkdir -p "$APP/Contents/Resources"
cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"
codesign --force --deep --sign - "$APP"

if [ -e "$INSTALLED_APP" ] && [ ! -d "$INSTALLED_APP" ]; then
    printf 'Install target exists and is not an app bundle: %s\n' "$INSTALLED_APP" >&2
    exit 1
fi
ditto "$APP" "$INSTALLED_APP"

if [ -L "$DESKTOP_LINK" ]; then
    CURRENT_TARGET=$(readlink "$DESKTOP_LINK")
    if [ "$CURRENT_TARGET" != "$INSTALLED_APP" ]; then
        ln -sfn "$INSTALLED_APP" "$DESKTOP_LINK"
    fi
elif [ -e "$DESKTOP_LINK" ]; then
    printf 'Desktop target already exists; leaving it untouched: %s\n' "$DESKTOP_LINK" >&2
    exit 1
else
    ln -s "$INSTALLED_APP" "$DESKTOP_LINK"
fi

printf 'Built: %s\nInstalled: %s\nDesktop launcher: %s\n' "$APP" "$INSTALLED_APP" "$DESKTOP_LINK"
