#!/bin/bash
# Build the menu bar app, install it to ~/Applications/Orca Autoswitch.app and (re)launch it.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP="$HOME/Applications/Orca Autoswitch.app"
pkill -x OrcaAutoswitchMenuBar || true
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/OrcaAutoswitchMenuBar "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns "$APP/Contents/Resources/"   # redraw with: swift make-app-icon.swift
codesign --force --sign - "$APP"
# Re-register so Finder/Apps/Spotlight drop the cached blank icon of the previous bundle
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
open "$APP"
echo "Installed: $APP"
